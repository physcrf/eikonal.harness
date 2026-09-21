;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:dsh.settings.settings/tests)

(def-suite settings-suite
  :description "The user-settings seam: registration, resolution, writes, and events.")

(in-suite settings-suite)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun boot (&optional options)
  "Load the memory provider with OPTIONS and answer (VALUES CTX PROVIDER FIBER)."
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'memory-settings options)))
    (values ctx (cordis:context-get ctx 'settings) fiber)))

(defun booted (&optional options)
  "Load the memory provider and answer CTX, requiring the service.

A load that failed signals here rather than answering NIL."
  (multiple-value-bind (ctx provider fiber) (boot options)
    (declare (ignore fiber))
    (unless provider
      (error "the memory settings provider did not mount"))
    ctx))

;;; ---------------------------------------------------------------------------
;;; Observation
;;; ---------------------------------------------------------------------------

(defvar *updates* '()
  "Every `settings/updated` emission the current test's listener recorded, newest first.")

(defun record-updates (ctx)
  "Record every `settings/updated` emission into *UPDATES*."
  (setf *updates* '())
  (cordis:context-on ctx 'settings/updated
                     (lambda (ns next prev source)
                       (push (list :ns ns :next next :prev prev :source source) *updates*)))
  (values))

(defun recorded-updates ()
  "The recorded emissions, oldest first."
  (nreverse *updates*))

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (cordis:message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*."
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
    (let* ((results (run 'settings-suite))
           (passed (results-status results)))
      (explain! results)
      (format t "~&~:[FAILED~;PASSED~]: Harness settings seam Common Lisp port~%"
              passed)
      (unless passed
        (error "The harness settings seam test suite failed."))
      passed)))
