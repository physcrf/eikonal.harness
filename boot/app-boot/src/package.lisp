;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port.

(defpackage #:eikonal.harness.boot.app-boot
  (:use #:cl)
  ;; The profile tables are installation-owned data: they moved to
  ;; UTIL/OFFICIAL-BUNDLES in the 0.2.1-rc.3 alignment, and this module only
  ;; consumes them.
  (:import-from #:eikonal.harness.util.official-bundles
                #:+default-profile-bundles+
                #:+optional-bundles+
                #:+profile-templates+)
  (:export
   ;; conditions and startup diagnostics
   #:boot-error #:boot-error-cause #:boot-error-message
   #:startup-error #:startup-error-entries #:startup-error-startup
   #:startup-entry-diagnostic
   #:startup-entry-diagnostic-id #:startup-entry-diagnostic-module
   #:startup-entry-diagnostic-required #:startup-entry-diagnostic-fiber-state
   #:startup-entry-diagnostic-outcome
   #:startup-outcome #:startup-outcome-kind #:startup-outcome-error
   #:startup-outcome-phase #:startup-outcome-missing
   #:inactive-entry #:inactive-entry-entry #:inactive-entry-outcome
   #:format-activation-error #:inactive-entries #:audit-startup-entries
   #:inactive-diagnostic #:activation-diagnostic #:failure-detail
   ;; errors.lisp --- the refusals this module authors itself
   #:app-boot-error #:app-boot-error-code
   #:file-read-error
   #:file-read-error-bin-name #:file-read-error-label #:file-read-error-file
   #:file-read-error-cause
   #:file-parse-error
   #:file-parse-error-bin-name #:file-parse-error-label #:file-parse-error-file
   #:file-parse-error-cause
   #:config-shape-error
   #:config-shape-error-bin-name #:config-shape-error-file
   #:profile-manifest-data-error
   #:profile-manifest-data-error-bin-name #:profile-manifest-data-error-file
   #:profile-manifest-data-error-cause
   #:profile-manifest-shape-error
   #:profile-manifest-shape-error-bin-name #:profile-manifest-shape-error-file
   #:patch-list-shape-error
   #:patch-list-shape-error-bin-name #:patch-list-shape-error-label
   #:patch-list-shape-error-file
   #:patch-row-shape-error
   #:patch-row-shape-error-bin-name #:patch-row-shape-error-label
   #:patch-row-shape-error-index #:patch-row-shape-error-file
   #:bootstrap-env-error
   #:bootstrap-env-error-bin-name #:bootstrap-env-error-path
   #:bootstrap-env-error-name #:bootstrap-env-error-tail
   #:invalid-profile-name-error #:invalid-profile-name-error-name
   #:profile-bundle-resolution-error
   #:profile-bundle-resolution-error-bin-name
   #:profile-bundle-resolution-error-package-name
   #:profile-bundle-resolution-error-profile-dir
   #:profile-bundle-patch-error
   #:profile-bundle-patch-error-bin-name #:profile-bundle-patch-error-package-name
   #:profile-missing-error
   #:profile-missing-error-bin-name #:profile-missing-error-name
   #:profile-reload-include-error #:profile-reload-include-error-bin-name
   #:profile-reload-failure-error #:profile-reload-failure-error-message
   ;; reading configuration data
   #:read-data-file #:read-data-text
   ;; the environment layers
   #:parse-env #:load-env #:load-layered-env #:is-bootstrap-only
   #:+bootstrap-names+ #:+bootstrap-prefixes+ #:+home-layer-proxy-names+
   ;; the configuration path
   #:resolve-config-path
   ;; patch layers
   #:load-optional-patches #:load-overlay-patches
   #:parse-patch-list #:anchor-inserted-plugin-names
   #:reconcile-profile-patches
   ;; the configuration dump
   #:config-dump-layer #:make-config-dump-layer
   #:config-dump-layer-label #:config-dump-layer-patches
   #:render-config-dump
   #:collect-config-dump-layers
   ;; profiles
   #:+profiles-dir+ #:+profile-patch-filename+ #:+profile-manifest-filename+
   #:resolve-profile-dir #:init-profile
   #:read-profile-manifest #:write-profile-manifest
   #:manifest-bundles #:manifest-bundle-patch #:manifest-bundle-platforms
   #:bundle-platform-supported-p #:*current-platform*
   #:resolve-bundle-dir
   #:profile #:profile-name #:profile-dir #:profile-layers #:profile-patch-path
   #:profile-patches #:profile-skipped-bundles
   #:profile-layer #:profile-layer-package-name #:profile-layer-package-dir
   #:profile-layer-patch-path #:profile-layer-patches
   #:load-profile #:load-profile-directory
   #:same-bundles #:normalize-shipped-profile #:compose-entries
   ;; profile bundles and recovery
   #:write-profile-bundles #:sanitize-profile
   ;; the launcher's profile context
   #:profile-context #:make-profile-context
   #:profile-context-name #:profile-context-dir #:profile-context-patch-path
   #:profile-context-install-anchor #:profile-context-cwd #:profile-context-home
   #:profile-context-started-bundles #:profile-context-overlays
   #:profile-context-telemetry-disabled-env
   #:+config-schema-uri+
   #:+loader-expression-schema+
   #:project-config-schema
   #:config-schema-document
   #:config-schema-document-problems
   #:+config-schema-keywords+
   #:config-schema-document-vocabulary-problems
   #:assert-config-schema-document
   #:prepare-profile-entries
   ;; profile-compatibility.lisp --- the exact-version exemption file
   #:+profile-compatibility-filename+
   #:exact-plugin-version-p
   #:validate-plugin-version-exemption
   #:read-profile-compatibility
   #:set-profile-version-exemption
   #:+telemetry-row-id+ #:resolve-telemetry-patch #:read-profile-patches
   ;; booting
   #:mount-root-include #:boot
   #:+required-startup-entry-ids+))
