;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A session store, a projection registry, and the inbox facade the upstream
;;;; cases build their subjects out of.  The registry is mounted separately from
;;;; the store on purpose: one case populates a session BEFORE the registry exists,
;;;; so the reconstruction is what reads the log.

(in-package #:dsh.core.agent-loop/tests)

(def-suite agent-loop-suite
  :description "The agent loop's projection layer: the two surface-message folds and the durable inbox projection and facade.")

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL compares conses pairwise but takes general vectors by identity, so a state
or message holding an array would never match a literal one.  This compares
vectors element-wise and conses pairwise, in order, and falls back to EQUAL."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun contains (needle haystack)
  "Whether NEEDLE appears in HAYSTACK."
  (and haystack (search needle haystack) t))

(defun field (object name)
  "NAME's value in the wire object OBJECT."
  (json-object-field object name))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defparameter +owned-source+ "@deepseek-ai/dsh-system-prompt"
  "The plugin both projected messages are attributed to.

Spelled literally here rather than read from the module, as the upstream suites
spell their own fixtures: it is a persisted wire value, and a case that read it
from the module could not catch a change to it.")

(defun store-ctx ()
  "A fresh context with a session store mounted."
  (let ((ctx (make-context)))
    (context-plugin ctx 'session-store)
    ctx))

(defun with-projections (ctx)
  "CTX with a projection registry mounted as well."
  (context-plugin ctx 'session-projection-registry)
  ctx)

(defun full-ctx ()
  "A fresh context with both plugins mounted."
  (with-projections (store-ctx)))

(defun store-of (ctx)
  "The session store mounted on CTX."
  (context-get ctx +sessions-service-name+))

(defun projections-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun create-session (ctx id &optional options)
  "Create a session through CTX's store, owned by CTX's fiber."
  (session-store-create (store-of ctx) ctx id options))

(defun register-inbox (ctx)
  "Register the standard inbox projection on CTX's registry, answering its disposer."
  (session-projection-registry-register (projections-of ctx) ctx
                                        +inbox-projection-definition+))

;;; ---------------------------------------------------------------------------
;;; Messages and agents
;;; ---------------------------------------------------------------------------

(defun user-text (text &key plugin)
  "One user message holding TEXT, attributed to PLUGIN or to the user."
  (create-user-message (vector (list :type :text :text text))
                       (if plugin
                           (list :kind :plugin :plugin plugin)
                           (list :kind :user))))

(defclass stub-agent (agent)
  ((inbox :initform nil)
   (ctx :initform nil))
  (:documentation
   "A live agent with the members the dispatcher's carrier reads, and defaults.

The original's `stubAgent' object literal; a class is what an interface is here."))

(defun stub-agent (id &optional session)
  "One live agent named ID over SESSION, or over a fresh session named ID."
  (make-instance 'stub-agent :id id :session (or session (session-create id))))

(defun inbox-agent (&optional (id "inbox"))
  "A context, a session, a stub agent, and the inbox over them.

Answers a plist holding `:CTX', `:SESSION', `:AGENT', and `:INBOX'."
  (let* ((ctx (full-ctx))
         (session (create-session ctx id))
         (agent (stub-agent id session)))
    (register-inbox ctx)
    (list :ctx ctx :session session :agent agent
          :inbox (make-react-loop-inbox (projections-of ctx) session
                                        (agent-events ctx agent)))))

(defun reconstruct-persisted-inbox (id populate)
  "Populate a session before any registry exists, then reconstruct and answer the failure.

POPULATE receives the session and appends the splice history.  The registry is
mounted only after it runs, so the reconstruction — not the append — is what reads
the log, which is the case's whole point."
  (let* ((ctx (store-ctx))
         (session (create-session ctx id)))
    (funcall populate session)
    (with-projections ctx)
    (let* ((agent (stub-agent id session))
           (inbox (make-react-loop-inbox (projections-of ctx) session
                                         (agent-events ctx agent))))
      (register-inbox ctx)
      (let ((condition (signalled-condition (lambda () (inbox-next-turn inbox)))))
        (unless condition
          (error "persisted inbox reconstruction unexpectedly succeeded"))
        condition))))

(defun watch (ctx name key)
  "Answer a thunk answering KEY of every NAME payload dispatched through CTX.

The collected values are read through the closure rather than returned from here:
a Common Lisp list is a value, so handing it out at subscription time would hand
out the empty list the listener is about to push onto."
  (let ((collected '()))
    (context-on ctx name (lambda (payload) (push (getf payload key) collected)))
    (lambda () (reverse collected))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'agent-loop-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-loop Common Lisp port~%" passed)
    (unless passed
      (error "The harness agent-loop test suite failed."))
    passed))