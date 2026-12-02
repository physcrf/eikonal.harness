;;;; package.lisp --- package definition
;;;;
;;;; The shapes TYPES.TS upstream declares are plists here, and the accessors
;;;; below are what a reader uses in place of the original's property reads.
;;;; See the source file header for the shapes.
;;;;
;;;; This is the P3 port of the legacy DeepSeek request-field registry.  One
;;;; package for the module, and the native service protocol is USEd because the
;;;; registry is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are
;;;; specializations.
;;;;
;;;; DEEPSEEK-LLM-API-EXTENSIONS is the key the tree provides the service under
;;;; and every provider resolves it by.  It is a symbol of this package now; the
;;;; adapter's `:provide' mapping names it, so a second package spelling the same
;;;; name would intern a second key.  DEEPSEEK-LLM-API-EXTENSIONS-SERVICE is the
;;;; class and its own native name, which is why the two differ.

(defpackage #:eikonal.harness.native.deepseek-llm-api-extensions
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the key a consumer resolves the service by
   #:deepseek-llm-api-extensions

   ;; the native service and its constructor arguments
   #:deepseek-llm-api-extensions-service
   #:make-deepseek-llm-api-extensions-service
   #:deepseek-llm-api-extensions-service-context
   #:deepseek-llm-api-extensions-service-providers
   #:deepseek-llm-api-extensions-service-provider-order
   #:deepseek-llm-api-extensions-service-disposers

   ;; registration and preparation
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
