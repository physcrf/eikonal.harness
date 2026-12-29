;;;; package.lisp --- package definition for the native sandbox policy home
;;;;
;;;; Port of EIKONAL.HARNESS.SANDBOX.SANDBOX-POLICY into the native package.  The
;;;; package is the native port's own; the native service protocol is USEd
;;;; because SANDBOX-POLICY is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; This package owns every name the retired source module published: the
;;;; service key, the closed mode vocabulary, the three readers, the mode write
;;;; path, the resolution protocol, and the refusal family.  A consumer imports
;;;; them from here; there is no second package spelling the same object.
;;;;
;;;; Everything the module publishes is exported.

(defpackage #:eikonal.harness.native.sandbox-policy
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-array
    #:schema-const
    #:schema-default
    #:schema-object
    #:schema-string
    #:schema-union
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:eikonal.harness.native.session
                #:event-type
                #:sandbox-mode-event-mode
                #:session-append
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:export
   ;; the service name
   #:+sandbox-policy-service-name+

   ;; the mode vocabulary and its one write path
   #:+sandbox-modes+
   #:sandbox-mode-p
   #:set-sandbox-mode

   ;; the native service, its constructor, and its constructor arguments
   #:sandbox-policy
   #:make-sandbox-policy
   #:sandbox-policy-configuration
   #:sandbox-policy-context
   #:sandbox-policy-projections
   #:sandbox-policy-system-prompt
   #:sandbox-policy-default-mode
   #:sandbox-policy-workspace-root
   #:sandbox-policy-extra-roots
   #:sandbox-policy-resolve
   #:sandbox-policy-override-of

   ;; the configuration
   #:sandbox-policy-config
   #:make-sandbox-policy-config
   #:sandbox-policy-config-mode
   #:sandbox-policy-config-workspace-root
   #:sandbox-policy-config-extra-roots

   ;; the rendered policy and the runtime-context name
   #:+policy-context-name+
   #:+mode-projection-key+
   #:render-policy-context

   ;; the refusals this module authors
   #:sandbox-policy-error
   #:sandbox-policy-error-code
   #:workspace-root-not-absolute-error
   #:unreachable-mode-error
   #:unreachable-mode-error-mode))
