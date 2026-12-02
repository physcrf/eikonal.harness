;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.credentials/tests)

(def-suite credentials-suite
  :description "The two credential key grammars and the seam over them.")

(in-suite credentials-suite)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun boot (&optional seed)
  "Mount the memory provider with SEED and answer (VALUES CTX FIBER).

The provider is constructed with SEED and CONTEXT and mounted through the compat
adapter, provided under the seam's own key — the two steps a deployment row
performs, and the reading the P3 recipe records for a ported service's fixture."
  (let* ((ctx (cordis:make-context))
         (provider (make-memory-credentials :seed seed :context ctx)))
    (values ctx
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list provider)
                   :provide (list (cons :memory-credentials
                                        +credentials-service-name+)))))))

(defun booted (&optional seed)
  "Mount the memory provider with SEED and answer CTX, requiring the service.

A load that failed signals here rather than answering NIL."
  (multiple-value-bind (ctx fiber) (boot seed)
    (declare (ignore fiber))
    (host-service ctx +credentials-service-name+)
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

(eikonal.harness.util.test-support:define-test-runner
    run-tests credentials-suite "Harness credential seam Common Lisp port")
