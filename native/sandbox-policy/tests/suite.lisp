;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The source fixture mounted the Cordis plugin `sandbox-policy' with
;;;; `context-plugin' and read it back with `context-get'.  The native service is
;;;; constructed from the projection registry and the optional prompt registry and
;;;; mounted through EIKONAL.HARNESS.TEST-SUPPORT.SANDBOX-POLICY-TESTKIT, whose
;;;; `:provide' mapping publishes it under the consumer-visible key.  A case that
;;;; used to load the plugin now calls MOUNT-NATIVE-SANDBOX-POLICY; the rest of the
;;;; assertions are the source suite's, unchanged.

(in-package #:eikonal.harness.native.sandbox-policy/tests)

(def-suite sandbox-policy-suite
  :description "The native sandbox policy service: the deployment fallbacks, per-session resolution, and the request-time contribution.")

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
  "Load the Cordis PLUGIN under CTX, re-signalling a failed load.

Only the prompt registry is still a Cordis plugin in this suite; the policy
service itself is mounted by MOUNT-NATIVE-SANDBOX-POLICY."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-registry (ctx)
  "Mount the projection registry the policy service requires to activate."
  (mount-native-session-projection ctx))

(defun mounted (&optional config)
  "Mount a projection registry and the native policy service, answering CTX.

No system prompt is mounted: a deployment may enforce a policy without ever
rendering it, which is the composition every non-prompt case here uses."
  (let ((ctx (make-context)))
    (mount-registry ctx)
    (mount-native-sandbox-policy ctx config)
    ctx))

(defun prompt-mounted (&optional config)
  "Mount a system prompt, a projection registry, and the native policy service."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (mount-registry ctx)
    (mount-native-sandbox-policy ctx config)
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
this port spells NIL — a header omitting the field is one the field's own
validation refuses."
  (session-create id
                  :header (list* :version +session-format-version+
                                 :id id :created-at 0 :is-seeded nil
                                 (when cwd (list :cwd cwd)))))

(defclass test-agent (agent)
  ((inbox :initform nil)
   (ctx :initform nil))
  (:documentation
   "A live agent over one session, with the members this module never reads
defaulted."))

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

(eikonal.harness.util.test-support:define-test-runner
    run-tests sandbox-policy-suite "Harness sandbox policy native service")
