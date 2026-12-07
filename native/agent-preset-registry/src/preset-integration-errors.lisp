;;;; errors.lisp --- the declarative row's refusal family
;;;;
;;;; The source plugin let the schema library signal a plain ERROR carrying the first
;;;; issue's message.  The native port re-homes that refusal as one named
;;;; condition whose CODE a boundary can project: a malformed row refuses to load
;;;; instead of registering a half-formed definition.

(in-package #:eikonal.harness.native.agent-preset-integration)

(define-condition agent-preset-configuration-error (error)
  ((code :initform :agent-preset-configuration
         :reader agent-preset-configuration-error-code
         :documentation "The stable code a projection switches on.")
   (issues :initarg :issues :initform '()
           :reader agent-preset-configuration-error-issues
           :documentation
           "The schema issues, each a list whose first element is the message."))
  (:documentation
   "A row's configuration does not satisfy +AGENT-PRESET-CONFIG-SCHEMA+.

The condition is signalled before the definition reaches the registry, so a
refused row registers nothing at all.")
  (:report (lambda (condition stream)
             (format stream "invalid agent-preset configuration: ~{~a~^; ~}"
                     (mapcar #'first
                             (agent-preset-configuration-error-issues condition))))))
