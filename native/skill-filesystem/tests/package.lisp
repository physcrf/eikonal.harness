;;;; package.lisp --- test package
;;;;
;;;; The native module's package is used, because the service, the provider, the
;;;; frontmatter reader, and the condition family are resolved by the names a
;;;; consumer would read.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.SKILL is imported from rather than used: the cases mount the real
;;;; registry, read its snapshots, and register runtime skills, and USE would
;;;; adopt the whole registry vocabulary into this namespace.  EIKONAL.HARNESS.NATIVE.FS is
;;;; imported from for the same reason — the fixture subclasses the abstract
;;;; service and the stubs signal its typed error.  CORDIS is used, as the
;;;; sibling native suites use it, because the fixtures mount the compat bridge
;;;; and emit events through it.

(defpackage #:eikonal.harness.native.skill-filesystem/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.skill-filesystem)
  (:import-from #:eikonal.harness.native.skill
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
  (:import-from #:eikonal.harness.native.fs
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
  (:import-from #:eikonal.harness.native.fs-local
                #:directory-entry-names
                #:probe
                #:probe-no-follow
                #:path-info-type
                #:path-info-version
                #:path-info-size
                #:resolve-local-target
                #:local-target-target-key
                #:read-whole-text)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-reason)
  (:import-from #:eikonal.harness.util.home-paths
                #:join-path)
  (:export #:run-tests))
