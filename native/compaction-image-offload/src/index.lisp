;;;; index.lisp --- the image-offload recovery service
;;;;
;;;; Port of `packages/compaction/compaction-image-offload/src/index.ts'.  When an
;;;; image-capable route fails a request with `IMAGE_OFFLOAD_REQUIRED', the service
;;;; records one `image/offload' decision selecting the oldest retained input
;;;; occurrences and retries through the agent or compaction summary error
;;;; waterfall.  Every route sends placeholder text for those occurrences in
;;;; subsequent requests.
;;;;
;;;; The mount does two things, both kept as disposers so deactivation withdraws
;;;; them together: it registers the `image/offload' projection with the sessions
;;;; store, and it mounts the two recovery listeners.  A repair is a durable
;;;; surface change, not a provider retry: it spends no retry budget and logs no
;;;; retry event.
;;;;
;;;; Differences from the original, and from the legacy Cordis port:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defplugin-class' with `:inject' and a fiber-scoped ACTIVATE
;;;;     becomes COMPACTION-IMAGE-OFFLOAD-SERVICE, a plain native service.  The
;;;;     session store, the agent registry, the registration context, and the
;;;;     host's listener capability are constructor arguments, so no body resolves
;;;;     a service through `cordis:context-get'.  ACTIVATE keeps every disposer;
;;;;     DEACTIVATE runs them in reverse.  The class is not a `cordis:service'
;;;;     subclass, and the package therefore names no Cordis symbol at all.
;;;;   `ctx.sessions.registerMessageProjection' is
;;;;     SESSION-STORE-REGISTER-MESSAGE-PROJECTION
;;;;     The same registration; the store arrives as the SESSIONS constructor
;;;;     argument and the call takes the registering CONTEXT so the contribution
;;;;     is an effect on that context's fiber.  The returned disposer is one of
;;;;     the service's own, so disposal no longer depends on the plugin fiber.
;;;;   `ctx.on' is the host's listener capability
;;;;     ON is a function `(NAME HANDLER)' answering the disposer, the same
;;;;     capability the compat bridge's LISTENER-CAPABILITY hands a native service
;;;;     (the reading EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC and
;;;;     EIKONAL.HARNESS.NATIVE.SESSION-PROJECTION-CACHE take).
;;;;   The two listeners are functions of a payload plist and a continuation
;;;;     `ctx.on('agent/request-error', ({ agent, failure }, next) => …)' receives
;;;;     a destructured payload; a Common Lisp waterfall hands the whole payload
;;;;     plist and the continuation, so each listener reads its members with
;;;;     `getf'.  The decisions are the two exported functions below, which a
;;;;     caller can also exercise directly — the reading EIKONAL.HARNESS.LLM.LLM-RETRY takes
;;;;     for its own `agent/request-error' policy.
;;;;   A promise-returning listener answers its value
;;;;     The original returns `Promise.resolve({ kind: 'retry' })' or a boolean;
;;;;     there is no promise here, so each listener answers the decision itself.
;;;;   `error instanceof LlmError' is a TYPEP test
;;;;     The summary listener matches only the typed LLM failure; the agent
;;;;     listener reads the same facts from the payload's failure snapshot, which
;;;;     is what the loop hands it.
;;;;   `signal?.throwIfAborted()' is a helper
;;;;     The optional summary signal is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, whose
;;;;     reason is rethrown when it has already aborted — the reading
;;;;     EIKONAL.HARNESS.SHELL.BASH-SANDBOX and EIKONAL.HARNESS.SHELL.TOOL-BASH-PERSISTENT take.
;;;;   The agent registry is a constructor argument even though no listener reads it
;;;;     The original injects `agents' so the plugin only loads once that service
;;;;     exists; the native composition expresses the same mandatory dependency as
;;;;     the AGENTS constructor argument, which the hosted rule resolves before the
;;;;     service starts.  The recovery listener reads the agent from the waterfall
;;;;     payload, so the instance itself is not otherwise needed.

(in-package #:eikonal.harness.native.compaction-image-offload)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +compaction-image-offload-inject+
    (list +agents-service-name+ +sessions-service-name+)
  :test #'equalp
  :documentation "The services the original plugin injected, in its own order.

The native service takes both instances as constructor arguments; this constant is
the row's `:inject' and hosted-rule spelling.  Both are symbols imported from the
packages that register them: a context resolves a name by identity, so a symbol of
this package's own spelling would never match the registration.")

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
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service compaction-image-offload-service
    (:documentation
     "The image-offload recovery service: one projection and two waterfalls.

SESSIONS is the store the `image/offload' projection is registered on; AGENTS is
the agent registry the original injected (kept as a constructor argument so the
composition starts it first, though the listeners read their agent from the
payload); CONTEXT is the registration context the projection contribution is
scoped to; ON is the host's listener capability `(NAME HANDLER)' answering the
disposer.  ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse.")
  ((sessions :initarg :sessions
             :reader compaction-image-offload-service-sessions)
   (agents :initarg :agents
           :reader compaction-image-offload-service-agents)
   (context :initarg :context
            :reader compaction-image-offload-service-context)
   (on :initarg :on
       :reader compaction-image-offload-service-on)
   (disposers :initform '()
              :accessor compaction-image-offload-service-disposers)))

(defmethod activate ((service compaction-image-offload-service))
  "Register the `image/offload' projection and the two recovery listeners.

The projection registration comes first, then the request listener, then the
summary listener; every disposer is kept, and a registration that fails part way
rolls back the ones already made, so a failed ACTIVATE leaves no contribution
behind."
  (let ((sessions (compaction-image-offload-service-sessions service))
        (context (compaction-image-offload-service-context service))
        (on (compaction-image-offload-service-on service))
        (disposers '())
        (success nil))
    (unwind-protect
         (progn
           (push (session-store-register-message-projection
                  sessions context +image-offload-projection+)
                 disposers)
           (push (funcall on 'agent/request-error
                          (lambda (payload next)
                            (offload-recover-request-error payload next)))
                 disposers)
           (push (funcall on 'compaction/summary-error
                          (lambda (payload next)
                            (offload-recover-summary-error payload next)))
                 disposers)
           (setf (compaction-image-offload-service-disposers service)
                 (nreverse disposers))
           (setf success t)
           service)
      (unless success
        (dolist (dispose disposers)
          (funcall dispose))
        (setf (compaction-image-offload-service-disposers service) '())))))

(defmethod deactivate ((service compaction-image-offload-service))
  "Withdraw the two listeners and the projection registration in reverse.

A failed ACTIVATE calls the same rollback itself, so every step is safe after a
partial start: an empty disposer list makes this a no-op."
  (dolist (dispose (reverse (compaction-image-offload-service-disposers service)))
    (funcall dispose))
  (setf (compaction-image-offload-service-disposers service) '())
  (values))
