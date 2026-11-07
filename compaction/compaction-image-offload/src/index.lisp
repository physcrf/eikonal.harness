;;;; index.lisp --- the image-offload recovery plugin
;;;;
;;;; Port of `packages/compaction/compaction-image-offload/src/index.ts'.  When an
;;;; image-capable route fails a request with `IMAGE_OFFLOAD_REQUIRED', the plugin
;;;; records one `image/offload' decision selecting the oldest retained input
;;;; occurrences and retries through the agent or compaction summary error
;;;; waterfall.  Every route sends placeholder text for those occurrences in
;;;; subsequent requests.
;;;;
;;;; The mount does two things, both on the plugin's own fiber so unloading it
;;;; withdraws them together: it registers the `image/offload' projection with
;;;; the sessions store, and it mounts the two recovery listeners.  A repair is a
;;;; durable surface change, not a provider retry: it spends no retry budget and
;;;; logs no retry event.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN, and the injected names are symbols
;;;;     `export const name = \'compaction-image-offload\'' and
;;;;     `inject = [\'agents\', \'sessions\']' name the plugin and its mandatory
;;;;     services.  A `defplugin' names it by the symbol it is defined with, and
;;;;     `:inject' lists the service names this port resolves by (see
;;;;     EIKONAL.HARNESS.SHELL.SHELL's +SHELL-SERVICE-NAME+ for why those are symbols).
;;;;   `ctx.sessions.registerMessageProjection' is
;;;;     SESSION-STORE-REGISTER-MESSAGE-PROJECTION
;;;;     The same registration; the store is resolved through
;;;;     +SESSIONS-SERVICE-NAME+, and the call takes the registering context so
;;;;     the contribution is an effect on this plugin's fiber.
;;;;   The two listeners are functions of a payload plist and a continuation
;;;;     `ctx.on(\'agent/request-error\', ({ agent, failure }, next) => …)' receives
;;;;     a destructured payload; a Common Lisp waterfall hands the whole payload
;;;;     plist and the continuation, so each listener reads its members with
;;;;     `getf'.  The decisions are the two exported functions below, which a
;;;;     caller can also exercise directly — the reading EIKONAL.HARNESS.LLM.LLM-RETRY takes
;;;;     for its own `agent/request-error' policy.
;;;;   A promise-returning listener answers its value
;;;;     The original returns `Promise.resolve({ kind: \'retry\' })' or a boolean;
;;;;     there is no promise here, so each listener answers the decision itself.
;;;;   `error instanceof LlmError' is a TYPEP test
;;;;     The summary listener matches only the typed LLM failure; the agent
;;;;     listener reads the same facts from the payload's failure snapshot, which
;;;;     is what the loop hands it.
;;;;   `signal?.throwIfAborted()' is a helper
;;;;     The optional summary signal is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, whose
;;;;     reason is rethrown when it has already aborted — the reading
;;;;     EIKONAL.HARNESS.SHELL.BASH-SANDBOX and EIKONAL.HARNESS.SHELL.TOOL-BASH-PERSISTENT take.

(in-package #:eikonal.harness.compaction.compaction-image-offload)

;;; ---------------------------------------------------------------------------
;;; Reading one failure
;;; ---------------------------------------------------------------------------

(defun %offload-required-p (failure)
  "Whether FAILURE is an image-offload-required failure naming a count.

FAILURE is a serializable LLM failure snapshot.  The code must be
IMAGE_OFFLOAD_REQUIRED and the offload count must be present; a count of zero is
present, and answers NIL further down because nothing remains to omit."
  (and (equal (getf failure :code) +image-offload-required-code+)
       (llm-failure-offload-images failure)
       t))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has aborted, or answer NIL.

The original's `signal?.throwIfAborted()' with an absent signal is a no-op, which
is what a NIL SIGNAL answers here."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

;;; ---------------------------------------------------------------------------
;;; The two recovery decisions
;;; ---------------------------------------------------------------------------

(defun offload-recover-request-error (payload next)
  "Decide what one failed agent request attempt does next.

PAYLOAD is the `agent/request-error' waterfall's payload: the :AGENT whose
session is repaired and the :FAILURE the attempt produced.  NEXT is the
downstream continuation, answering the decision it reached.

Answers `(:kind :retry)' after recording one durable omission of the oldest
retained input occurrences, and the downstream's decision when the failure is not
an image-offload-required one or nothing remained to omit."
  (let ((failure (getf payload :failure)))
    (if (not (%offload-required-p failure))
        (funcall next)
        (let ((session (agent-session (getf payload :agent))))
          (if (offload-oldest-images session
                                     (surface-manager-nodes (session-surface session))
                                     (llm-failure-offload-images failure))
              (list :kind :retry)
              (funcall next))))))

(defun offload-recover-summary-error (payload next)
  "Decide what one failed summarization request does next.

PAYLOAD is the `compaction/summary-error' waterfall's payload: the :SESSION
containing the selected input, the :SOURCE-EVENT-SEQS in request order, the :ERROR
the summarizer threw, and its optional :SIGNAL.  NEXT is the downstream
continuation.

Answers T after recording one durable omission, which tells the provider to
re-derive and re-price its selection and retry, and the downstream's decision when
the error is not a typed image-offload-required LLM failure or nothing remained to
omit.  An already-aborted signal is rethrown before anything is recorded."
  (let ((error (getf payload :error)))
    (if (not (and (typep error 'llm-error)
                  (%offload-required-p (llm-error-failure error))))
        (funcall next)
        (progn
          (%throw-if-aborted (getf payload :signal))
          (if (offload-oldest-images (getf payload :session)
                                     (getf payload :source-event-seqs)
                                     (llm-error-offload-images error))
              t
              (funcall next))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class compaction-image-offload () ()
  :inject (list +agents-service-name+ +sessions-service-name+))

(defmethod cordis:activate ((plugin compaction-image-offload) scope)
  "Mount the `image/offload' projection and the two recovery listeners.

Both the projection and the two listeners are effect-scoped to this plugin's
fiber, so disposing it withdraws all three together; the last case of the suite
proves the listener is gone after a disposal."
  (declare (ignore scope))
  (let ((ctx (cordis:lifecycle-plugin-ctx plugin)))
  (session-store-register-message-projection
   (cordis:context-get ctx +sessions-service-name+)
   ctx
   +image-offload-projection+)
  (cordis:context-on ctx 'agent/request-error
                     (lambda (payload next)
                       (offload-recover-request-error payload next)))
  (cordis:context-on ctx 'compaction/summary-error
                     (lambda (payload next)
                       (offload-recover-summary-error payload next)))
  nil))
