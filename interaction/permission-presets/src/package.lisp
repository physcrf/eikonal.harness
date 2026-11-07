;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose root
;;;; `index.ts' carries the whole runtime and whose `types.ts' and `client.ts' are
;;;; type-only outlets with no runtime content.  A Common Lisp package has no
;;;; type-only module, so the shapes `types.ts' declares live in the docstrings of
;;;; the functions that carry them and everything the module publishes is exported
;;;; from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the two knob vocabularies and their canonical write paths, the
;;;; session log and store, the projection registry, the shell capability fact,
;;;; the command registry, and the settings provider.  `CORDIS' and `SCHEMASTERY'
;;;; stay qualified — the framework and the configuration vocabulary.

(defpackage #:eikonal.harness.interaction.permission-presets
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
                #:session
                #:+sessions-service-name+
                #:session-append
                #:session-store
                #:session-store-create
                #:session-store-get
                #:session-store-list
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-modes+
                #:set-sandbox-mode)
  (:import-from #:eikonal.harness.interaction.user-approval
                #:+approval-policies+
                #:+approval-service-name+
                #:set-approval-policy
                #:approval-service-set-policy)
  (:import-from #:eikonal.harness.shell.shell
                #:+shell-service-name+
                #:shell-executor
                #:shell-sandbox-mode)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:projection-handle-state-of
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.settings.settings
                #:settings
                #:settings-install-section)
  (:import-from #:eikonal.harness.interaction.commands
                #:+commands-service-name+
                #:command-definition-id
                #:command-runtime-register)
  (:export
   ;; the module's own names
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
   #:preset-spec
   #:preset-spec-p
   #:ensure-preset-spec
   #:make-preset-spec

   ;; the service and its reads and writes
   #:permission-preset-service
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
