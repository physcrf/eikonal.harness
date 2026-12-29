;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  Everything this module consumes from another seam is imported
;;;; rather than reached through a package prefix — the reading the rest of this
;;;; checkout settled on: this is a consumer of those vocabularies and not an
;;;; extension of them.
;;;;
;;;; The tool registry lends the definition builder, the registration call, the
;;;; service name a consumer resolves, and the execution record the body reads;
;;;; the terminal registry lends the owner-scoped sessions a shell IS; the agent
;;;; vocabulary lends the owner and its own scope; the session vocabulary the cwd a
;;;; spawned shell starts in; the timeout package the per-command deadline; and the
;;;; crypto package the marker nonce.
;;;;
;;;; The native service protocol is USEd rather than imported: the module defines
;;;; one service, and ACTIVATE/DEACTIVATE are the two generic functions it
;;;; specializes on.  HOST stays qualified: the service still owns a registration
;;;; context — its effect on the fiber and the validation error a refused
;;;; configuration raises — but no service is ever resolved through
;;;; a context lookup.

(defpackage #:eikonal.harness.native.tool-bash-persistent
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:tool-definition-plist
                #:execution-agent
                #:execution-signal)
  (:import-from #:eikonal.harness.native.terminal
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
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-ctx
                #:agent-id
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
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
   ;; the native service and its configuration
   #:tool-bash-persistent-service
   #:make-tool-bash-persistent-service
   #:tool-bash-persistent-service-context
   #:tool-bash-persistent-service-services
   #:tool-bash-persistent-service-configuration
   #:+tool-bash-persistent-inject+

   ;; the configuration
   #:+default-description+
   #:tool-bash-persistent-config
   #:make-tool-bash-persistent-config
   #:tool-bash-persistent-config-backend-type
   #:tool-bash-persistent-config-timeout-ms
   #:tool-bash-persistent-config-max-output-chars
   #:tool-bash-persistent-config-description
   #:+numeric-config-fields+
   #:safe-integer-p
   #:blank-p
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
   #:install-persistent-shells-cleanup
   #:shells-get
   #:shells-reset
   #:shells-close
   #:shells-live-id
   #:call-serialized
   #:retained-scrollback
   #:respond-to-session-exit
   #:execute-command

   ;; the tool and the service's registration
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
   #:shell-not-initialized-error))
