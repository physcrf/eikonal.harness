;;;; package.lisp --- package definition for the native permission presets
;;;;
;;;; The native port's own package.  One package for the module, because upstream
;;;; is one npm package whose root `index.ts' carries the whole runtime and whose
;;;; `types.ts' and `client.ts' are type-only outlets with no runtime content.
;;;;
;;;; This module owns the whole vocabulary a consumer reads: the service key and
;;;; the module constants, the PRESET-SPEC class and its readers, the shared
;;;; approval vocabulary it folds presets from, the service protocol, and the
;;;; refusal family.  The module owns every name it publishes, so no re-export
;;;; shim is part of the surface.
;;;;
;;;; The two knob vocabularies and their canonical write paths are imported from
;;;; the seams that own them, not reached through a package prefix: the sandbox
;;;; modes and SET-SANDBOX-MODE from EIKONAL.HARNESS.NATIVE.SANDBOX-POLICY, and
;;;; the approval policies and their write paths from
;;;; EIKONAL.HARNESS.NATIVE.USER-APPROVAL.  The native service protocol is USEd
;;;; because PERMISSION-PRESET-SERVICE is a DEFINE-SERVICE class whose ACTIVATE
;;;; and DEACTIVATE are specializations.  HOST stays qualified at the event and
;;;; effect sites, as the sibling native packages keep it.

(defpackage #:eikonal.harness.native.permission-presets
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-boolean
    #:schema-const
    #:schema-description
    #:schema-min
    #:schema-object
    #:schema-required
    #:schema-string
    #:schema-union)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:event-data
                #:event-type
                #:session-append
                #:session-store-list)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-modes+
                #:set-sandbox-mode)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-policies+
                #:+approval-service-name+
                #:approval-config-policy
                #:approval-service-set-policy
                #:set-approval-policy)
  (:import-from #:eikonal.harness.native.shell
                #:+shell-service-name+
                #:shell-sandbox-mode)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.settings
                ;; the provider instance's class and the consumer install hook,
                ;; plus the service key the injection waits for
                #:settings
                #:settings-install-section)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-definition-id
                #:command-runtime-register)
  (:export
   ;; the service key and the module's shared vocabulary
   #:+permission-presets-service-name+
   #:+permission-presets-inject+
   #:+custom-preset+
   #:+auto-preset+
   #:+permission-settings-namespace+
   #:+permissions-projection-key+
   #:+catalog-changed-event+

   ;; the preset vocabulary
   #:preset-spec
   #:preset-spec-sandbox
   #:preset-spec-approval
   #:preset-spec-name
   #:preset-spec-description
   #:preset-spec-p
   #:ensure-preset-spec
   #:make-preset-spec

   ;; the native service, its constructor, and its constructor arguments
   #:permission-preset-service
   #:make-permission-preset-service
   #:permission-preset-service-context
   #:permission-preset-service-shell
   #:permission-preset-service-approval
   #:permission-preset-service-sessions
   #:permission-preset-service-projections
   #:permission-preset-service-settings
   #:permission-preset-service-commands
   #:permission-preset-service-configuration
   #:permission-preset-service-default-entry

   ;; the protocol the source module publishes
   #:permission-preset-service-names
   #:permission-preset-service-catalog
   #:permission-preset-service-current
   #:permission-preset-service-default-preset
   #:permission-preset-service-resolve
   #:permission-preset-service-option-of
   #:permission-preset-service-set
   #:permission-preset-service-register-auto

   ;; the configuration
   #:permission-presets-config
   #:make-permission-presets-config
   #:permission-presets-config-presets
   #:permission-presets-config-default-preset

   ;; the refusals this module authors itself
   #:permission-presets-error
   #:permission-presets-error-code
   #:custom-preset-name-reserved-error
   #:auto-preset-name-reserved-error
   #:unconfined-executor-error
   #:default-preset-unmatched-error
   #:permission-projection-missing-error
   #:unknown-preset-error
   #:unknown-preset-error-name
   #:unknown-preset-error-known
   #:auto-preset-already-registered-error
   #:auto-preset-without-integration-error))
