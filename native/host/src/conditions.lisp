;;;; conditions.lisp --- the refusals the host authors itself
;;;;
;;;; The service protocol already names a missing dependency, a duplicate
;;;; registration, a dependency cycle, an unknown service, a failed activation,
;;;; and an inactive service; those conditions are imported and re-exported so
;;;; the service protocol keeps one vocabulary.  What is left are the failures
;;;; only a runtime with effects, dispatch, a loader, and a startup audit can
;;;; produce.

(in-package #:eikonal.harness.native.host)

(defmacro cleanup-ignoring-errors (&body body)
  "Run BODY as a teardown step; its failure must not mask the condition being
unwound.

This is the sanctioned L2/L4 swallow of docs/condition-protocol.md: only cleanup
and unmount paths may use it.  It answers BODY's values on success and NIL on
failure, so it replaces IGNORE-ERRORS without changing behaviour -- but it states
the policy at the call site, which is what RH3.3's zero-IGNORE-ERRORS target asks
for."
  `(handler-case (progn ,@body)
     (error (condition)
       (declare (ignore condition))
       nil)))


;;; ---------------------------------------------------------------------------
;;; A base for everything this system signals
;;; ---------------------------------------------------------------------------

(define-condition host-error (error)
  ((message :initarg :message :initform "native host error"
            :reader host-error-message))
  (:report (lambda (condition stream)
             (write-string (host-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; Effects and dispatch
;;; ---------------------------------------------------------------------------

(define-condition inactive-effect-error (host-error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "INACTIVE-EFFECT: the context has already been disposed" stream))))

(define-condition invalid-effect-error (host-error)
  ((value :initarg :value :initform nil :reader invalid-effect-error-value))
  (:report (lambda (condition stream)
             (format stream "an effect returned ~s, which is neither a disposer nor a list of them"
                     (invalid-effect-error-value condition)))))

(define-condition aggregate-error (error)
  ((errors :initarg :errors :initform '() :reader aggregate-error-errors)
   (detail :initarg :detail :initform "dispatch failed"
           :reader aggregate-error-detail))
  (:report (lambda (condition stream)
             (format stream "~a: ~d failure~:p~%~{~a~^~%~}"
                     (aggregate-error-detail condition)
                     (length (aggregate-error-errors condition))
                     (mapcar #'princ-to-string (aggregate-error-errors condition))))))

;;; ---------------------------------------------------------------------------
;;; Loader entries
;;; ---------------------------------------------------------------------------

(define-condition service-entry-error (host-error)
  ((name :initarg :name :initform nil :reader service-entry-error-name))
  (:report (lambda (condition stream)
             (format stream "no hosted service rule is registered for ~s"
                     (service-entry-error-name condition)))))

(define-condition entry-mount-failed (condition)
  ((name :initarg :name :initform nil :reader entry-mount-failed-name)
   (failure :initarg :failure :reader entry-mount-failed-failure))
  (:documentation
   "One loader entry failed to mount; RETRY-SERVICE, SKIP-SERVICE, and ABORT-START
are available to a handler.

A plain CONDITION rather than an ERROR, so signalling it does not trip an ambient
handler for `error' (a test runner's, for example) before this boundary can
decide.  Without a handler the loader records the entry :FAILED and keeps
mounting its siblings — the documented isolation.  A handler may retry the entry,
disable it, or abort the whole mount, in which case FAILURE — the typed
SERVICE-ACTIVATION-FAILED condition — is what is re-signalled.")
  (:report (lambda (condition stream)
             (format stream "mounting entry ~s failed: ~a"
                     (entry-mount-failed-name condition)
                     (entry-mount-failed-failure condition)))))

(define-condition startup-error (host-error)
  ((entries :initarg :entries :initform '() :reader startup-error-entries)
   (cause :initarg :cause :initform nil :reader startup-error-cause))
  (:report (lambda (condition stream)
             (write-string (host-error-message condition) stream))))
