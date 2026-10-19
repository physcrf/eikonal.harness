;;;; package.lisp --- package definition
;;;;
;;;; The shapes TYPES.TS upstream declares are plists here, and the accessors
;;;; below are what a reader uses in place of the original's property reads.
;;;; See the source file header for the shapes.

(defpackage #:eikonal.harness.llm.deepseek-llm-api-extensions
  (:use #:cl)
  (:export
   ;; the service, registered under this name
   #:deepseek-llm-api-extensions
   #:api-extension-register
   #:api-extensions-prepare
   ;; the request one provider prepares a field from
   #:api-extension-request-body
   #:api-extension-request-session-id
   #:api-extension-request-purpose
   #:api-extension-request-signal
   ;; one wire-keyed object's field
   #:api-extension-field
   ;; one provider's answer
   #:api-extension-value
   #:api-extension-accept
   ;; what preparation returns
   #:api-extensions-fields
   #:api-extensions-accept
   ;; several acceptance failures at once
   #:api-extension-acceptance-error
   #:api-extension-acceptance-errors
   ;; the refusals this module authors itself
   #:deepseek-llm-api-extensions-error
   #:deepseek-llm-api-extensions-error-code
   #:invalid-field-name-error
   #:field-already-registered-error
   #:field-already-registered-error-field
   #:field-not-lossless-json-error
   #:field-not-lossless-json-error-field
   #:field-not-lossless-json-error-value))
