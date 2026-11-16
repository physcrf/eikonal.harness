;;;; errors.lisp --- the refusal a malformed DEFCONFIG definition raises
;;;;
;;;; A definition error, not a runtime refusal: the condition is signalled while
;;;; the macro expands, so it has no outcome projection and no caller-facing
;;;; wire shape.  It stays in this leaf system so DEFCONFIG does not depend on
;;;; the settings service's error hierarchy.

(in-package #:eikonal.harness.settings.config)

(define-condition defconfig-error (error)
  ((code :initarg :code :reader defconfig-error-code)
   (message :initarg :message :reader defconfig-error-message))
  (:default-initargs :code :defconfig)
  (:documentation
   "A DEFCONFIG form that cannot be expanded into a view and its schema.

CODE is the stable tag (`:DEFCONFIG`); MESSAGE is the sentence naming the
offending slot.  This is a programming error in a definition, not a runtime
refusal, so it stays outside HARNESS.ERROR's tool/outcome projection.")
  (:report (lambda (condition stream)
             (write-string (defconfig-error-message condition) stream))))
