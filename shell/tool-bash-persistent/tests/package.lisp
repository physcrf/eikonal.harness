;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the tool registry, the terminal registry, the agent registry, the
;;;; session store, and — for the end-to-end cases — the shell backend and the
;;;; local subprocess provider, mounted exactly as a deployment mounts them.

(defpackage #:dsh.shell.tool-bash-persistent/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.shell.tool-bash-persistent
                #:tool-bash-persistent
                #:+default-description+
                #:+config-schema+
                #:+numeric-config-fields+
                #:safe-integer-p
                #:blank-p
                #:check-config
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
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-schemas
                #:tool-runtime-register
                #:define-tool)
  (:import-from #:dsh.terminal.terminal
                #:+terminals-service-name+
                #:terminal-session-service
                #:terminal-list
                #:terminal-kill
                #:terminal-read
                #:terminal-register-backend
                #:terminal-session-snapshot-session-id)
  (:import-from #:dsh.terminal.terminal-bash
                #:bash-terminal-backend
                #:backend-spawn-terminal
                #:make-bash-terminal-backend)
  (:import-from #:dsh.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-runtime
                #:subprocess-spawn-terminal
                #:spawn-terminal-spec-env)
  (:import-from #:dsh.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-registry
                #:agent-registry-register)
  (:import-from #:dsh.core.session
                #:+session-format-version+
                #:+sessions-service-name+
                #:session-store
                #:session-store-create)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
