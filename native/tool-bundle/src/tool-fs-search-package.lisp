;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with seven
;;;; source files: `index.ts' carries the service and its configuration, `glob.ts'
;;;; and `grep.ts' the two tool definitions, `search-core.ts' the shared spawn and
;;;; retention plumbing, `presentation.ts' the result card, and `direct-call.ts'
;;;; the shared top-level-call gate.  `index.ts' re-exports the rest, so the module
;;;; is one namespace.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the tool registry lends the definition builder, the registration call,
;;;; the lookup, and the service name; the prompt registry the section registration
;;;; and the centrally allocated placement; the subprocess seam the spawn, the
;;;; handle, the collected readers, the executable lookup and its not-found
;;;; failure; the spill seam the save and the saved artifact; the output-retention
;;;; seam the two retainers; the session and agent seams the caller's cwd and
;;;; session id; and the shared harness.error base the refusal family extends.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.  HOST stays qualified: the
;;;; service still owns a registration context, and the `fs/observed' /
;;;; `fs/*-intent' event channels are the surrounding tree's, not a service
;;;; lookup.

(defpackage #:eikonal.harness.native.tool-fs-search
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-parse
                #:json-stringify
                #:json-object-p
                #:json-object-field
                #:json-error)
  (:import-from #:eikonal.harness.util.output-retention
                #:make-item-retainer
                #:item-retainer-push
                #:item-retainer-finish
                #:retained-items-items
                #:retained-items-truncated
                #:retained-items-seen
                #:retained-items-kept
                #:make-text-retainer
                #:text-retainer-push
                #:text-retainer-finish
                #:retained-text-text
                #:retained-text-truncated)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.native.llm
                #:define-harness-error
                #:harness.error
                #:harness.error.code
                #:harness.error.message
                #:harness.error.cause)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-get
                #:tool-runtime-register
                #:tool-definition-plist)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-get-section-order)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-header
                #:session-header-cwd
                #:session-header-id)
  (:import-from #:eikonal.harness.native.subprocess
                #:+subprocess-service-name+
                #:subprocess-spawn
                #:subprocess-handle-done
                #:subprocess-handle-terminate
                #:subprocess-handle-collected
                #:subprocess-collected-stdout
                #:subprocess-collected-stderr
                #:subprocess-output-reader-read-from
                #:subprocess-resolve-executable
                #:subprocess-executable-not-found-error)
  (:import-from #:eikonal.harness.native.spill
                #:spill-store
                #:save-text
                #:spill-ref-locator
                #:spill-ref-retrieval-hint
                #:spill-ref-bytes)
  (:export
   ;; the native service and its configuration
   #:tool-fs-search-service
   #:make-tool-fs-search-service
   #:tool-fs-search-service-context
   #:tool-fs-search-service-services
   #:tool-fs-search-service-configuration
   #:+tool-fs-search-inject+
   #:tool-fs-search-config
   #:make-tool-fs-search-config
   #:tool-fs-search-config-sample-over-cap-glob-results
   #:tool-fs-search-config-glob-max-results
   #:tool-fs-search-config-grep-max-matches
   #:tool-fs-search-config-grep-max-line-bytes
   #:tool-fs-search-config-search-meta-max-bytes
   #:tool-fs-search-config-raw-output-max-bytes
   #:tool-fs-search-config-grace-ms
   #:tool-fs-search-config-stderr-max-bytes
   #:tool-fs-search-config-timeout-ms
   #:resolve-tool-fs-search-config
   #:register-tool-fs-search

   ;; the search failure family
   #:search-error
   #:search-error-code
   #:rg-not-found-error
   #:invalid-search-argument-error
   #:invalid-search-argument-error-message
   #:invalid-config-value-error
   #:invalid-config-value-error-name

   ;; search-core: the shared execution plumbing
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

   ;; the shared top-level-call gate
   #:accepted-direct-call-value

   ;; presentation
   #:group-matches-by-file
   #:grep-search-meta
   #:glob-search-meta
   #:search-view-from-meta

   ;; glob
   #:+glob-max-results+
   #:+glob-vcs-excludes+
   #:parse-glob-args
   #:build-glob-command
   #:format-glob-output
   #:sample-across-top-level
   #:present-glob-call
   #:present-glob-result
   #:apply-glob-tool

   ;; grep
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
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-call-id
                #:execution-name
                #:execution-parent
                #:execution-signal))
