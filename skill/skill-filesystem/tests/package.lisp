;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the plugin, the provider, the
;;;; frontmatter reader, and the condition family are resolved by the names a
;;;; consumer would read.
;;;;
;;;; DSH.SKILL.SKILL is imported from rather than used: the cases mount the real
;;;; registry, read its snapshots, and register runtime skills, and USE would
;;;; adopt the whole registry vocabulary into this namespace.  DSH.FS.FS is
;;;; imported from for the same reason — the fixture subclasses the abstract
;;;; service and the stubs signal its typed error.  CORDIS is used, as the
;;;; sibling plugin suites use it, because the fixtures mount plugins and emit
;;;; events through it.

(defpackage #:dsh.skill.skill-filesystem/tests
  (:use #:cl #:fiveam #:cordis #:dsh.skill.skill-filesystem)
  (:import-from #:dsh.skill.skill
                #:+skills-service-name+
                #:skill-registry
                #:skill-registry-list
                #:skill-registry-snapshot
                #:skill-registry-get
                #:skill-registry-register
                #:skill-registry-register-provider
                #:skill-catalog-snapshot-skills
                #:skill-catalog-snapshot-complete
                #:skill-summary-name
                #:skill-summary-description
                #:skill-summary-source
                #:skill-summary-invocation
                #:skill-summary-path
                #:skill-summary-resource-base
                #:skill-summary-when-to-use
                #:skill-definition-content
                #:skill-definition-invocation
                #:skill-definition-metadata
                #:skill-definition-path
                #:skill-definition-when-to-use
                #:skill-invocation-policy-model-invocable
                #:skill-invocation-policy-user-invocable
                #:skill-resource-base-kind
                #:skill-resource-base-path
                #:skill-provider
                #:skill-provider-list
                #:skill-provider-name
                #:make-skill-provider-control)
  (:import-from #:dsh.fs.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-resolve
                #:file-system-process-path
                #:file-system-file-url
                #:file-system-stat
                #:file-system-lstat
                #:file-system-read-text
                #:file-system-list-dir
                #:fs-target-display-path
                #:fs-target-target-key
                #:make-fs-error
                #:+fs-not-found-code+)
  (:import-from #:dsh.fs.fs-local
                #:directory-entry-names
                #:probe
                #:probe-no-follow
                #:path-info-type
                #:path-info-version
                #:path-info-size
                #:resolve-local-target
                #:local-target-target-key
                #:read-whole-text)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-reason)
  (:import-from #:dsh.util.home-paths
                #:join-path)
  (:export #:run-tests))