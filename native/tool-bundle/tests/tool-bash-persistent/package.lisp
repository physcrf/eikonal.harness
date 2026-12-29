;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the tool registry, the terminal registry, the agent registry, the
;;;; session store, and — for the end-to-end cases — the shell backend and the
;;;; local subprocess provider, mounted exactly as a deployment mounts them.
;;;;
;;;; The module is mounted as a native service through the native host, so the
;;;; suite also needs that bridge and the tool registry it resolves the instances
;;;; with; the service-name constants are imported so a fixture can spell the read
;;;; a hosted rule performs.

(defpackage #:eikonal.harness.native.tool-bash-persistent/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.util.test-support #:signals-p #:signalled-with)
  (:import-from #:eikonal.harness.native.tool-bash-persistent
                #:tool-bash-persistent-service
                #:make-tool-bash-persistent-service
                #:+tool-bash-persistent-inject+
                #:+default-description+
                #:make-tool-bash-persistent-config
                #:tool-bash-persistent-config-backend-type
                #:tool-bash-persistent-config-timeout-ms
                #:tool-bash-persistent-config-max-output-chars
                #:+numeric-config-fields+
                #:safe-integer-p
                #:blank-p
                #:resolve-config
                #:validate-config
                #:+truncated-message+
                #:+lost-prefix-message+
                #:+shell-reset-message+
                #:+timeout-status-marker+
                #:+timeout-code+
                #:+tool-name+
                #:command-markers
                #:make-command-markers
                #:command-markers-nonce
                #:command-markers-start
                #:command-markers-end
                #:captured-output
                #:make-captured-output
                #:captured-output-text
                #:captured-output-incomplete
                #:captured-output-exit-code
                #:maybe-truncate
                #:quote-for-bash
                #:wrap-command
                #:trim-trailing-newline
                #:command-output
                #:partial-output
                #:append-status-marker
                #:render-captured
                #:render-shell-exit-status
                #:persistent-shells
                #:make-persistent-shells
                #:install-persistent-shells-cleanup
                #:shells-get
                #:shells-reset
                #:shells-close
                #:shells-live-id
                #:call-serialized
                #:retained-scrollback
                #:execute-command
                #:bash-tool-definition
                #:register-persistent-bash
                #:persistent-bash-error
                #:persistent-bash-error-code
                #:empty-backend-type-error
                #:invalid-config-number-error
                #:invalid-config-number-error-name
                #:empty-description-error
                #:empty-command-error
                #:missing-owner-error
                #:shell-not-initialized-error)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-schemas
                #:tool-runtime-register
                #:define-tool)
  (:import-from #:eikonal.harness.native.terminal
                #:+terminals-service-name+
                #:terminal-session-service
                #:make-terminal-session-service
                #:terminal-list
                #:terminal-kill
                #:terminal-read
                #:terminal-register-backend
                #:terminal-session-snapshot-session-id)
  (:import-from #:eikonal.harness.native.terminal-bash
                #:bash-terminal-backend
                #:backend-spawn-terminal
                #:make-bash-terminal-backend)
  (:import-from #:eikonal.harness.native.subprocess
                #:+subprocess-service-name+
                #:subprocess-runtime
                #:subprocess-spawn-terminal
                #:spawn-terminal-spec-env)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-registry
                #:agent-registry-register)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:+sessions-service-name+
                #:session-store
                #:session-store-create)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
