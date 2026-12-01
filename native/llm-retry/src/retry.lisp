;;;; retry.lisp --- provider-routed model-request retry decisions
;;;;
;;;; Port of @deepseek-ai/dsh-llm-retry (src/index.ts), the decision core.
;;;;
;;;; One failed request attempt arrives with the route that served it, the failure
;;;; it produced, and the retry policy that route's registration captured.  This
;;;; file decides what happens next: delegate the failure downstream, or schedule
;;;; a retry after a delay.  The delay is the provider's own instruction when it
;;;; gave one that fits the policy's ceiling, and jittered exponential backoff
;;;; otherwise.  A scheduled retry is recorded before its wait and the attempt that
;;;; follows is recorded after it, so a durable log shows a wait in progress.  One
;;;; retry identity spans the whole chain, and the chain's count is keyed by the
;;;; route and the policy, so a policy change starts a fresh budget.
;;;;
;;;; Shapes:
;;;;
;;;;   payload      (:turn N :step N :provider "…" :failure FAILURE
;;;;                 :retry-policy POLICY :signal ABORT-SIGNAL)
;;;;   environment  (:state-of FUNCTION :append FUNCTION :delay FUNCTION
;;;;                 :warn FUNCTION :lifetime ABORT-SIGNAL [:random FUNCTION])
;;;;   state entry  (:retry N :retry-id "…")
;;;;   decision     (:kind :retry)  or whatever the downstream continuation answers
;;;;
;;;; Nine differences from the original:
;;;;
;;;;   The plugin is ported beside the decision core
;;;;
;;;;     Upstream states both halves in one `apply`: the policy decisions, and the
;;;;     closure around them that injects `agents` and `sessionProjections`, reads
;;;;     the retry count out of a session projection, and writes two durable records
;;;;     into a session log.  Here the policy lives in this file and the closure in
;;;;     PLUGIN.LISP, and the closure hands the policy what it needs in ENVIRONMENT —
;;;;     the state read, the record append, the cancellable wait, the warning sink,
;;;;     and the plugin lifetime.  Upstream keeps those five operations private
;;;;     inside `apply`'s closure, where the policy reaches them lexically.
;;;;
;;;;   There is no asynchrony
;;;;
;;;;     `settleDownstream`'s await, the `active` set of in-flight recoveries and
;;;;     its drain on disposal, and the guard that stops a callback captured before
;;;;     disposal from entering the downstream policy all go: a Common Lisp
;;;;     continuation cannot outlive the call that made it.  What survives is the
;;;;     abort check, which is what the guard was protecting.
;;;;
;;;;   A retry policy key is spelled with PRIN1
;;;;
;;;;     The original spells it as a JSON array, which is what a JavaScript object
;;;;     key and a JSON field both need.  This port spells the same information in
;;;;     the same order — the mode, and in normal mode the ceiling and the sorted
;;;;     retryable codes, then the three backoff numbers — with PRIN1, and it
;;;;     normalizes an integral float to an integer because JavaScript has one
;;;;     number type.  The spelling is a string only because it must key a table;
;;;;     nothing parses it back.  See log.md for what changes if a session layer
;;;;     lands and persists it.
;;;;
;;;;   The provider's instruction is checked as a positive real
;;;;
;;;;     The original asks `Number.isFinite(...) && > 0`.  Here the test is
;;;;     `(and (realp hint) (plusp hint))`, which answers the same thing for every
;;;;     value that can reach the delay computation: an infinite instruction is
;;;;     greater than any finite ceiling, so the over-cap branch decides it, and a
;;;;     NaN is not positive.
;;;;
;;;;   A retry identity is a plain string
;;;;
;;;;     `RetryId` is a branded string whose constructor is an identity cast; the
;;;;     port mints the uuid directly, as it does for the five branded ids of
;;;;     eikonal.harness.native.llm.
;;;;
;;;;   The open-step route lookup is not ported
;;;;     `history.ts`'s `providerForOpenStep` has one production caller, the
;;;;     invariant companion below, which is not ported.
;;;;
;;;;   The invariant companion is not ported
;;;;     `invariant.ts` validates retry records through `ctx.invariants` and
;;;;     `ctx.sessions`; this port has neither service.  eikonal.harness.native.llm's
;;;;     `invariant.ts` was left behind for the same reason.
;;;;
;;;;   The session-projection unit lives with the plugin
;;;;     PLUGIN.LISP registers the `llmRetry` unit, because the registry it
;;;;     registers with is the same layer the listener needs.  What this file keeps
;;;;     instead is a table keyed by RETRY-STATE-KEY, which is what ENVIRONMENT's
;;;;     `:state-of` reads.
;;;;
;;;;   The plugin's config validator lives with the plugin
;;;;     PLUGIN.LISP declares it as the plugin's validator, so the loader refuses a
;;;;     `retryPolicy` stated at the executor's own top level before the body runs.

(in-package #:eikonal.harness.native.llm-retry)

(alexandria:define-constant +retry-event+ :llm/retry
  :test #'equalp
  :documentation "Name of the durable record written before one scheduled retry wait.

It is the session format's own type, which EIKONAL.HARNESS.CORE.SESSION lists as known and
EIKONAL.HARNESS.LLM.TOKEN-METER consumes.  Its data is :RETRY-ID, :TURN, :STEP, :PROVIDER,
:MODE, :POLICY-KEY, :RETRY, :MAX-RETRIES in normal mode only, :DELAY-MS, and
:FAILURE.")

(alexandria:define-constant +retry-started-event+ :llm/retry-started
  :test #'equalp
  :documentation "Name of the durable record written after one retry wait completes.

It is the session format's own type, as +RETRY-EVENT+ is.  Its data is
:RETRY-ID, :TURN, :STEP, and :RETRY.")

;;; ---------------------------------------------------------------------------
;;; The policy's identity
;;; ---------------------------------------------------------------------------

(defun %key-number (value)
  "VALUE as the key spells a number.

An integral float becomes an integer, because JavaScript has one number type and
the original's key is a JSON array of Numbers, where 500 and 500.0 are the same
entry."
  (if (and (floatp value) (= value (floor value)))
      (floor value)
      value))

(defun retry-policy-key (policy)
  "Stable identity of one resolved route POLICY, as a string.

Two policies that differ in any field the delay or the budget depends on get
different keys, and one that lists the same retryable codes in another order gets
the same key.  The mode is always in the key, so switching a route between normal
and always starts a fresh chain.  See the file header for the spelling."
  (if (eq (retry-policy-mode policy) :always)
      (prin1-to-string (list "always"
                             (%key-number (retry-policy-initial-delay-ms policy))
                             (%key-number (retry-policy-max-delay-ms policy))
                             (%key-number (retry-policy-jitter-ratio policy))))
      (prin1-to-string
       (list "normal"
             (%key-number (retry-policy-max-retries policy))
             (sort (map 'list #'identity (retry-policy-retryable-codes policy)) #'string<)
             (%key-number (retry-policy-initial-delay-ms policy))
             (%key-number (retry-policy-max-delay-ms policy))
             (%key-number (retry-policy-jitter-ratio policy))))))

(defun retry-state-key (provider policy-key)
  "The key one route's retry state is kept under.

A caller keeps a table of these, and ENVIRONMENT's `:state-of` reads it.  The
policy is part of the key, so a route whose policy changed counts from zero."
  (prin1-to-string (list provider policy-key)))

;;; ---------------------------------------------------------------------------
;;; The delay
;;; ---------------------------------------------------------------------------

(defun local-delay (policy retry random)
  "The locally scheduled delay before RETRY of one route POLICY, in milliseconds.

RETRY is the attempt number being scheduled, counting from one.  The delay doubles
per attempt up to the policy's ceiling, and RANDOM — a function answering a sample
in the inclusive zero-to-one range — widens or narrows it symmetrically around
one.  The result is clamped to the ceiling again, because jitter can push it back
over, and an integral float is spelled as an integer, because JavaScript has one
number type and the original records this value as a number rather than as the
float this port's jitter arithmetic produces."
  (let* ((exponent (min (1- retry) 1024))
         (exponential (min (* (retry-policy-initial-delay-ms policy)
                              (expt 2 exponent))
                           (retry-policy-max-delay-ms policy)))
         (jitter (+ (- 1 (retry-policy-jitter-ratio policy))
                    (* 2 (retry-policy-jitter-ratio policy) (funcall random)))))
    (%key-number (min (* exponential jitter) (retry-policy-max-delay-ms policy)))))

(defun %random (environment)
  "One jitter sample, from ENVIRONMENT's `:random` or from the host."
  (funcall (or (getf environment :random) (lambda () (random 1.0)))))

;;; ---------------------------------------------------------------------------
;;; The decision
;;; ---------------------------------------------------------------------------

(defun %aborted-p (signal lifetime)
  "Whether the request's SIGNAL or the plugin's LIFETIME has aborted."
  (or (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
      (eikonal.harness.util.timeout:abort-signal-aborted-p lifetime)))

(defun %settle-downstream (next)
  "NEXT's decision, or the failure that replaced it.

The original awaits `next()` inside a try so that a downstream policy's failure
becomes a value rather than escaping; here the call is the same shape without the
await."
  (handler-case (list :type :decision :decision (funcall next))
    (error (condition) (list :type :error :error condition))))

(defun %retry-backoff (environment payload policy policy-key retry retry-id delay-ms)
  "Record the scheduled wait, wait for it, then record the attempt that follows.

Answers NIL when the wait was cancelled — which is also what an already-aborted
request answers — and `(:kind :retry)` once the wait completed."
  (let* ((signal (getf payload :signal))
         (fused (eikonal.harness.util.timeout:fuse-abort-signals
                 (list signal (getf environment :lifetime)))))
    (when (eikonal.harness.util.timeout:abort-signal-aborted-p fused)
      (return-from %retry-backoff nil))
    (let ((data (list :retry-id retry-id
                      :turn (getf payload :turn)
                      :step (getf payload :step)
                      :provider (getf payload :provider)
                      :mode (retry-policy-mode policy)
                      :policy-key policy-key
                      :retry retry)))
      (when (eq (retry-policy-mode policy) :normal)
        (setf data (append data (list :max-retries (retry-policy-max-retries policy)))))
      (funcall (getf environment :append) +retry-event+
               (append data (list :delay-ms delay-ms
                                  :failure (getf payload :failure)))))
    (unless (funcall (getf environment :delay) delay-ms fused)
      (return-from %retry-backoff nil))
    (funcall (getf environment :append) +retry-started-event+
             (list :retry-id retry-id
                   :turn (getf payload :turn)
                   :step (getf payload :step)
                   :retry retry))
    (list :kind :retry)))

(defun recover-request-error (environment payload next)
  "Decide what one failed model request attempt does next.

PAYLOAD is the failed attempt: its :TURN and :STEP, the :PROVIDER that served it,
the :FAILURE it produced, the :RETRY-POLICY that route's registration captured —
NIL when no adapter served the request, which delegates — and the request's
:SIGNAL.  NEXT is the downstream continuation, answering the decision it reached.

The result is NIL when this policy reaches none, which means the request is over
or a wait was cancelled; the downstream's own decision when this policy delegates;
and `(:kind :retry)` when a retry was scheduled and its wait completed.

ENVIRONMENT carries what the port has no mechanism for: `:STATE-OF`, a function of
one state key answering the previous `(:retry N :retry-id \"…\")` entry or NIL;
`:APPEND`, a function of a record name and its data; `:DELAY`, a function of a
millisecond count and a signal answering whether the wait completed; `:WARN`, a
function of a control string and arguments for diagnostics; `:LIFETIME`, the
abort signal of whoever owns this policy; and optionally `:RANDOM`, one jitter
sample."
  (let ((policy (getf payload :retry-policy)))
    (when (null policy)
      (return-from recover-request-error (funcall next)))
    (when (eq (retry-policy-mode policy) :always)
      ;; An abort wins before the downstream strategy can run or retry: the guard
      ;; is read first, not after the delegated recovery has already settled.
      (when (%aborted-p (getf payload :signal) (getf environment :lifetime))
        (return-from recover-request-error nil))
      (let ((downstream (%settle-downstream next)))
        (when (eq (getf downstream :type) :error)
          (funcall (getf environment :warn) "~a"
                   (format nil "llm-retry: provider ~s always policy ignored a downstream recovery failure: ~a"
                           (getf payload :provider) (getf downstream :error))))
        (when (and (eq (getf downstream :type) :decision)
                   (eq (getf (getf downstream :decision) :kind) :retry))
          (return-from recover-request-error (getf downstream :decision)))))
    (when (and (eq (retry-policy-mode policy) :normal)
               (not (find (getf (getf payload :failure) :code)
                          (retry-policy-retryable-codes policy)
                          :test #'equal)))
      (return-from recover-request-error (funcall next)))
    (let* ((policy-key (retry-policy-key policy))
           (previous (funcall (getf environment :state-of)
                              (retry-state-key (getf payload :provider) policy-key)))
           (previous-retry (or (getf previous :retry) 0)))
      (when (and (eq (retry-policy-mode policy) :normal)
                 (>= previous-retry (retry-policy-max-retries policy)))
        (return-from recover-request-error (funcall next)))
      (let* ((retry (1+ previous-retry))
             (retry-id (or (getf previous :retry-id) (eikonal.harness.util.crypto:random-uuid)))
             (sample (lambda () (%random environment)))
             (hint (getf (getf payload :failure) :provider-retry-after-ms))
             (delay-ms
               (cond ((not (and (realp hint) (plusp hint)))
                      (local-delay policy retry sample))
                     ((> hint (retry-policy-max-delay-ms policy))
                      ;; An instruction past the ceiling is the provider's to give
                      ;; and the policy's to refuse; only an unbounded policy may
                      ;; answer it with its own delay.
                      (if (eq (retry-policy-mode policy) :normal)
                          (return-from recover-request-error (funcall next))
                          (local-delay policy retry sample)))
                     (t hint))))
        (%retry-backoff environment payload policy policy-key retry retry-id delay-ms)))))
