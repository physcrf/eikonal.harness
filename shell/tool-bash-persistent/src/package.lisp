;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  Everything this module consumes from another seam is imported
;;;; rather than reached through a package prefix — the reading the rest of this
;;;; checkout settled on: this is a consumer of those vocabularies and not an
;;;; extension of them.
;;;;
;;;; The tool registry lends the definition builder and the registration call, the
;;;; terminal registry lends the owner-scoped sessions a shell IS, the agent
;;;; vocabulary lends the owner, the session vocabulary the cwd a spawned shell
;;;; starts in, the timeout package the per-command deadline, and the crypto
;;;; package the marker nonce.

(defpackage #:eikonal.harness.shell.tool-bash-persistent
  (:use #:cl)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:tool-definition-plist)
  (:import-from #:eikonal.harness.terminal.terminal
                #:+terminals-service-name+
                #:terminal-list
                #:terminal-spawn
                #:terminal-start-send
                #:terminal-read
                #:terminal-kill
                #:terminal-send-request-text
                #:terminal-send-request-submit
                #:terminal-send-request-signal
                #:terminal-send-operation-done
                #:terminal-send-operation-read-output
                #:terminal-send-result-viewport
                #:terminal-send-result-wait-reason
                #:terminal-send-result-session-status
                #:terminal-send-result-truncated
                #:terminal-send-read-delta
                #:terminal-send-read-truncated
                #:terminal-read-result-text
                #:terminal-read-result-total-lines
                #:terminal-read-result-line-end
                #:terminal-read-result-truncated
                #:terminal-session-snapshot-session-id
                #:terminal-session-snapshot-status)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-ctx
                #:agent-id
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-cwd)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:make-deadline
                #:deadline
                #:deadline-signal
                #:deadline-dispose
                #:timeout-of
                #:timeout-reason
                #:timeout-reason-code
                #:timeout-reason-seconds
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:fuse-abort-signals)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:export
   ;; the plugin
   #:tool-bash-persistent

   ;; the configuration
   #:+default-description+
   #:+config-schema+
   #:+numeric-config-fields+
   #:safe-integer-p
   #:blank-p
   #:check-config
   #:resolve-config
   #:validate-config

   ;; the marker vocabulary and the output formatting
   #:+truncated-message+
   #:+lost-prefix-message+
   #:+shell-reset-message+
   #:+timeout-status-marker+
   #:+timeout-code+
   #:+scrollback-page-lines+
   #:+poll-interval-seconds+
   #:+tool-name+
   #:command-markers
   #:make-command-markers
   #:command-markers-start
   #:command-markers-end
   #:captured-output
   #:captured-output-text
   #:captured-output-incomplete
   #:captured-output-exit-code
   #:make-captured-output
   #:maybe-truncate
   #:quote-for-bash
   #:wrap-command
   #:trim-trailing-newline
   #:command-output
   #:partial-output
   #:append-status-marker
   #:render-captured
   #:render-shell-exit-status

   ;; the owner-scoped shell table
   #:persistent-shells
   #:persistent-shells-service
   #:persistent-shells-config
   #:persistent-shells-live
   #:make-persistent-shells
   #:shells-get
   #:shells-reset
   #:shells-close
   #:shells-live-id
   #:call-serialized
   #:retained-scrollback
   #:respond-to-session-exit
   #:execute-command

   ;; the tool and the plugin
   #:register-persistent-bash
   #:bash-tool-definition

   ;; failures
   #:persistent-bash-error
   #:persistent-bash-error-code
   #:empty-backend-type-error
   #:invalid-config-number-error
   #:invalid-config-number-error-name
   #:empty-description-error
   #:empty-command-error
   #:missing-owner-error
   #:shell-not-initialized-error)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-signal))
