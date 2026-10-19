;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.credentials.credentials/tests)

(def-suite credentials-suite
  :description "The two credential key grammars and the seam over them.")

(in-suite credentials-suite)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun boot (&optional seed)
  "Load the memory provider with SEED and answer (VALUES CTX FIBER)."
  (let ((ctx (cordis:make-context)))
    (values ctx (cordis:context-plugin ctx 'memory-credentials seed))))

(defun booted (&optional seed)
  "Load the memory provider with SEED and answer CTX, requiring the service.

A load that failed signals here rather than answering NIL."
  (multiple-value-bind (ctx fiber) (boot seed)
    (declare (ignore fiber))
    (cordis:context-get ctx 'credentials)
    ctx))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (cordis:message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*.

The service reports through its context logger, so the only way to observe what it
says is an exporter whose threshold admits WARN."
  (cordis:logger-service-add-exporter
   ctx
   (cordis:make-exporter
    :levels (let ((table (make-hash-table :test 'equal)))
              (setf (gethash :default table) cordis:+log-warn+)
              table)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status."
  (let ((*warnings* '()))
    (let* ((results (run 'credentials-suite))
           (passed (results-status results)))
      (explain! results)
      (format t "~&~:[FAILED~;PASSED~]: Harness credential seam Common Lisp port~%"
              passed)
      (unless passed
        (error "The harness credential seam test suite failed."))
      passed)))
