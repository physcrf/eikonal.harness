;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose whole
;;;; runtime content is `src/index.ts'.  The `defconfig' operator is imported
;;;; from EIKONAL.HARNESS.NATIVE.CONFIG; the native service protocol is USEd
;;;; because this module defines one service whose ACTIVATE/DEACTIVATE are
;;;; specializations.
;;;;
;;;; `@deepseek-ai/dsh-fs', `@deepseek-ai/dsh-skill', `@deepseek-ai/dsh-home-paths',
;;;; and `yaml' are reached through named imports because their functions and
;;;; readers are written far more often than package-prefixed.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.FS-LOCAL supplies the two host mechanics this provider's no-filesystem
;;;; fallback needs — DIRECTORY-ENTRY-NAMES and the read path — in place of the
;;;; original's `node:fs' calls.  That package's header states why enumerating
;;;; SBCL's DIRECTORY cannot stand in for a `readdir' that must keep dangling
;;;; links, and the whole checkout reads through it for the same reason.

(defpackage #:eikonal.harness.native.skill-filesystem
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.skill
                #:+skills-service-name+
                #:+bundled-skill-rank+
                #:skill-provider
                #:skill-provider-name
                #:skill-provider-list
                #:skill-provider-get
                #:skill-provider-control-signal
                #:skill-provider-control-invalidate
                #:skill-registry-register-provider
                #:skill-name-p
                #:skill-candidate-locator
                #:skill-summary-source
                #:make-skill-candidate
                #:make-skill-definition
                #:make-skill-directory-base
                #:make-skill-invocation-policy)
  (:import-from #:eikonal.harness.native.fs
                #:file-system-resolve
                #:file-system-stat
                #:file-system-read-text
                #:file-system-list-dir
                #:file-system-process-path
                #:fs-target-display-path
                #:fs-info-type
                #:fs-dir-entry-name
                #:fs-dir-entry-type
                #:fs-dir-entry-target
                #:fs-error
                #:+fs-not-found-code+
                #:+fs-not-directory-code+
                #:+fs-not-text-code+)
  (:import-from #:eikonal.harness.native.fs-local
                #:directory-entry-names
                #:probe
                #:probe-no-follow
                #:path-info-type
                #:resolve-local-target
                #:read-whole-text
                #:local-target-target-key)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.util.home-paths
                #:resolve-dsh-home
                #:join-path
                #:normalize-path
                #:home-directory)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-listen)
  (:export
   ;; the module's names and the row's inject spelling
   #:+plugin-name+
   #:+injects+
   #:skill-filesystem-config
   #:make-skill-filesystem-config
   #:skill-filesystem-config-provider-name
   #:skill-filesystem-config-include-default-roots
   #:skill-filesystem-config-dsh-home
   #:skill-filesystem-config-agents-home
   #:skill-filesystem-config-custom-skill-dirs
   #:skill-filesystem-config-bundled-skill-dir
   #:resolve-skill-filesystem-config
   #:register-skill-filesystem

   ;; the native service
   #:skill-filesystem-service #:make-skill-filesystem-service
   #:skill-filesystem-service-context
   #:skill-filesystem-service-services
   #:skill-filesystem-service-configuration

   ;; the provider
   #:file-system-skill-provider
   #:make-file-system-skill-provider
   #:file-system-skill-provider-dispose
   #:file-system-skill-provider-observe-host-mutation

   ;; the frontmatter reader, as a seam of its own
   #:parse-frontmatter
   #:yaml-parse

   ;; conditions
   #:skill-filesystem-error
   #:skill-filesystem-error-code
   #:frontmatter-error
   #:frontmatter-error-message
   #:skill-filesystem-thrown-error
   #:skill-filesystem-thrown-error-message
   #:skill-file-skipped
   #:skill-file-skipped-path
   #:skill-file-skipped-reason
   #:skill-file-skipped-cause))
