;;;; package.lisp --- package definition for the native permission presets
;;;;
;;;; The native port's own package.  One package for the module, because upstream
;;;; is one npm package whose root `index.ts' carries the whole runtime and whose
;;;; `types.ts' and `client.ts' are type-only outlets with no runtime content.
;;;;
;;;; Seven names are imported and re-exported from the legacy module, because
;;;; their identity is what makes the transition work:
;;;;
;;;;   +PERMISSION-PRESETS-SERVICE-NAME+
;;;;     The key a consumer resolves the service by.  The adapter's `:provide'
;;;;     alist maps this class's keyword onto this exact symbol, so both sides
;;;;     must name one key.
;;;;
;;;;   The shared module vocabulary
;;;;     +PERMISSION-PRESETS-INJECT+, +CUSTOM-PRESET+, +AUTO-PRESET+,
;;;;     +PERMISSION-SETTINGS-NAMESPACE+, +PERMISSIONS-PROJECTION-KEY+, and
;;;;     +CATALOG-CHANGED-EVENT+ are the names the source suite and the legacy
;;;;     service also read.  A second package spelling them would be a second
;;;;     object under EQ for the symbol constants, and the event name is one
;;;;     symbol every subscriber must share.
;;;;
;;;;   The PRESET-SPEC vocabulary
;;;;     The class and its readers are CLOS generics the legacy module defines.
;;;;     Importing them keeps `(typep value 'preset-spec)' true across both
;;;;     spellings, which is what the settings schema and the legacy functions
;;;;     rely on.
;;;;
;;;;   The refusal family
;;;;     The legacy service still signals these conditions and a consumer may
;;;;     catch them under either package.  Two packages spelling the same
;;;;     condition would be two classes, and no handler would catch the other
;;;;     one.
;;;;
;;;; The four internal accessors the legacy protocol reads are named with the
;;;; legacy package's own symbols at the slot definitions in INDEX.LISP.  They
;;;; are internal to the source module, so they are not imported here; naming the
;;;; slots through them is what lets every legacy function run over a native
;;;; instance.  The reverse direction — a native consumer over the legacy class —
;;;; is the forwarding method per protocol generic at the end of INDEX.LISP.
;;;;
;;;; The native service protocol is USEd because PERMISSION-PRESET-SERVICE is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;; CORDIS stays qualified at the event and effect sites, as the sibling native
;;;; packages keep it.

(defpackage #:eikonal.harness.native.permission-presets
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-type
                #:session-append
                #:session-store-list)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-modes+
                #:set-sandbox-mode)
  (:import-from #:eikonal.harness.interaction.user-approval
                #:+approval-policies+
                #:approval-service-set-policy
                #:set-approval-policy)
  (:import-from #:eikonal.harness.native.shell
                #:shell-sandbox-mode)
  (:import-from #:eikonal.harness.native.session-projection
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
  (:import-from #:eikonal.harness.interaction.permission-presets
                ;; the shared service key and module vocabulary
                #:+permission-presets-service-name+
                #:+permission-presets-inject+
                #:+custom-preset+
                #:+auto-preset+
                #:+permission-settings-namespace+
                #:+permissions-projection-key+
                #:+catalog-changed-event+
                ;; the preset vocabulary, shared so TYPEP agrees across spellings
                #:preset-spec
                #:preset-spec-p
                #:make-preset-spec
                #:ensure-preset-spec
                #:preset-spec-sandbox
                #:preset-spec-approval
                #:preset-spec-name
                #:preset-spec-description
                ;; the refusal family the legacy service still signals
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
                #:auto-preset-without-integration-error)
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
   #:permission-preset-service-disposers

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
   #:validate-config

   ;; the refusals this module shares with its legacy anchor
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
