;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:dsh.sandbox.sandbox-policy/tests)

(def-suite sandbox-policy-suite
  :description "The sandbox policy home: the deployment fallbacks, per-session resolution, and the request-time contribution.")

(in-suite sandbox-policy-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The failures that are not a typed error carry no class to match, so the report is
what this port can match — the same reason the original matches by message."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defmacro with-tmpdir ((value) &body body)
  "Run BODY with $TMPDIR set to VALUE, restoring the previous value after.

VALUE NIL means the variable is unset, which is the state a fresh process starts
in and the one the byte-stability case has to restore."
  `(let ((previous (uiop:getenv "TMPDIR"))
         (had-previous (not (null (uiop:getenv "TMPDIR")))))
     (unwind-protect
          (progn
            (if ,value
                (setf (uiop:getenv "TMPDIR") ,value)
                (sb-posix:unsetenv "TMPDIR"))
            ,@body)
       (if had-previous
           (setf (uiop:getenv "TMPDIR") previous)
           (sb-posix:unsetenv "TMPDIR")))))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------
;;; A case that needs a real path needs one that is unique per process and gone
;;; afterwards.  Every root is made through MAKE-SCRATCH-DIR, which remembers it,
;;; and RUN-TESTS removes everything remembered once the run is over — the
;;; original's `afterAll' teardown.

(defparameter *scratch-counter* 0
  "How many scratch directories this process has made, for unique names.")

(defparameter *scratch-roots* '()
  "Every scratch root this process has made and not yet removed.")

(defun make-scratch-dir ()
  "A fresh empty directory under the platform temporary area, remembered for teardown.

The name ends in a separator so the pathname is a directory one, which is what
makes MERGE-PATHNAMES place the probe INSIDE it rather than beside it."
  (let ((directory (merge-pathnames
                    (format nil "dsh-policy-~d-~d/" (sb-posix:getpid)
                            (incf *scratch-counter*))
                    (uiop:temporary-directory))))
    (ensure-directories-exist (merge-pathnames "probe" directory))
    (push directory *scratch-roots*)
    directory))

(defun remove-scratch-roots ()
  "Remove every scratch root this process made, ignoring one that is already gone."
  (dolist (root (shiftf *scratch-roots* '()))
    (ignore-errors
      (uiop:delete-directory-tree root :validate t :if-does-not-exist :ignore))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber.

Cordis records a startup failure on the fiber instead of signalling out of the
load, so a case that means to observe the failure calls FIBER-AWAIT, which
rethrows it."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-registry (ctx)
  "Mount the projection registry the policy service requires to activate."
  (load-plugin ctx 'session-projection-registry))

(defun mounted (&optional config)
  "Mount a projection registry and the policy service, answering CTX.

No system prompt is mounted: a deployment may enforce a policy without ever
rendering it, which is the composition every non-prompt case here uses."
  (let ((ctx (make-context)))
    (mount-registry ctx)
    (load-plugin ctx 'sandbox-policy config)
    ctx))

(defun prompt-mounted (&optional config)
  "Mount a system prompt, a projection registry, and the policy service."
  (let ((ctx (make-context)))
    (load-plugin ctx 'system-prompt)
    (mount-registry ctx)
    (load-plugin ctx 'sandbox-policy config)
    ctx))

(defun policy-of (ctx)
  "The policy service CTX provides, read by the name a consumer would use."
  (context-get ctx +sandbox-policy-service-name+))

;;; ---------------------------------------------------------------------------
;;; Sessions and agents
;;; ---------------------------------------------------------------------------

(defun new-session (id &optional cwd)
  "A detached session named ID, over CWD when one is stated.

The header is the minimal current one, and `:IS-SEEDED' is the stated JSON false
this port spells `:FALSE' — a header holding NIL would be holding null, which the
field does not admit."
  (session-create id
                  :header (append (list :version +session-format-version+
                                        :id id :created-at 0 :is-seeded :false)
                                  (when cwd (list :cwd cwd)))))

(defclass test-agent (agent)
  ((inbox :initform nil)
   (ctx :initform nil))
  (:documentation
   "A live agent over one session, with the members this module never reads
defaulted.

The original casts an object literal to `Agent'; here an interface is a class, so
the stub is a subclass that supplies the two members the port reads."))

(defun agent-for (session)
  "A live agent whose session is SESSION."
  (make-instance 'test-agent :id (session-id session) :session session))

;;; ---------------------------------------------------------------------------
;;; Reading the request-time contribution
;;; ---------------------------------------------------------------------------

(defun assemble-for (ctx session)
  "The assembly an agented request for SESSION produces."
  (system-prompt-assemble (context-get ctx +system-prompt-service-name+)
                          ctx
                          (list :agent (agent-for session))))

(defun context-entry (ctx session)
  "The `sandbox:policy' record in the assembly for SESSION, or NIL without one."
  (find "sandbox:policy" (getf (assemble-for ctx session) :contexts)
        :key (lambda (entry) (getf entry :name))
        :test #'equal))

(defun policy-context (ctx session)
  "The rendered `sandbox:policy' text for SESSION, or NIL without the entry."
  (let ((entry (context-entry ctx session)))
    (and entry (getf entry :text))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'sandbox-policy-suite))
         (passed (results-status results)))
    (remove-scratch-roots)
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness sandbox policy Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness sandbox policy test suite failed."))
    passed))
