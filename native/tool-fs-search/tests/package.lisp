;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture stands in
;;;; for a service it consumes, through that service's own package: the tool
;;;; registry, the prompt registry, the agent registry and session store, the
;;;; subprocess seam and its local provider, the spill seam, and the shared
;;;; harness.error vocabulary.

(defpackage #:eikonal.harness.native.tool-fs-search/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.tool-fs-search
                #:tool-fs-search-service
                #:make-tool-fs-search-service
                #:+tool-fs-search-inject+
                #:+config-schema+
                #:check-config
                #:resolve-tool-fs-search-config
                #:register-tool-fs-search
                #:search-error
                #:search-error-code
                #:rg-not-found-error
                #:invalid-search-argument-error
                #:invalid-config-value-error
                #:+raw-output-max-bytes+
                #:+search-timeout-ms+
                #:+search-stderr-max-bytes+
                #:+search-grace-ms+
                #:+search-meta-max-bytes+
                #:resolve-rg-path
                #:run-ripgrep
                #:to-workdir-relative
                #:preview-line
                #:retain-grep-matches
                #:retain-glob-paths
                #:try-save-formatted-result
                #:grep-match-path
                #:grep-match-line-number
                #:grep-match-line
                #:make-grep-match
                #:accepted-direct-call-value
                #:group-matches-by-file
                #:grep-search-meta
                #:glob-search-meta
                #:search-view-from-meta
                #:+glob-max-results+
                #:+glob-vcs-excludes+
                #:parse-glob-args
                #:build-glob-command
                #:format-glob-output
                #:sample-across-top-level
                #:present-glob-call
                #:present-glob-result
                #:apply-glob-tool
                #:+grep-max-matches+
                #:+grep-max-line-bytes+
                #:parse-grep-args
                #:build-grep-command
                #:format-grep-matches
                #:format-grep-output
                #:parse-grep-matches
                #:present-grep-call
                #:present-grep-result
                #:apply-grep-tool)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-register
                #:tool-runtime-schemas
                #:tool-runtime-get
                #:tool-runtime-execute
                #:tool-runtime-restrict
                #:define-tool
                #:+tool-aborted-before-dispatch+)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-section
                #:system-prompt-assemble
                #:system-prompt-get-section-order
                #:render-prompt)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-registry
                #:agent-registry-register)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:+sessions-service-name+
                #:session-create
                #:session-store
                #:session-store-create
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-runtime
                #:subprocess-spawn
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-terminate
                #:subprocess-handle-collected
                #:subprocess-output-reader
                #:subprocess-output-reader-read-from
                #:subprocess-resolve-executable
                #:subprocess-executable-not-found-error
                #:spawn-spec-argv
                #:spawn-spec-cwd
                #:spawn-spec-stdio
                #:spawn-spec-grace-ms
                #:spawn-spec-signal
                #:stdio-stdin
                #:stdio-stdout
                #:stdio-stderr
                #:collect-max-bytes)
  (:import-from #:eikonal.harness.subprocess.subprocess-local
                #:local-subprocess-runtime)
  (:import-from #:eikonal.harness.spill.spill
                #:spill-store
                #:save-text)
  (:import-from #:eikonal.harness.llm.llm
                #:create-user-message
                #:message-content)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-listen)
  (:export #:run-tests))
