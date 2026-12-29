;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `config.ts', `sanitize.ts', `session.ts', and `index.ts'.
;;;;
;;;; Every name this module consumes from another seam is imported rather than
;;;; reached through a package prefix, because this is a consumer of those
;;;; vocabularies and not an extension of them — the reading
;;;; EIKONAL.HARNESS.NATIVE.SUBPROCESS-LOCAL settled on.  The terminal seam lends the
;;;; backend, session, operation, and request shapes this module implements; the
;;;; subprocess seam lends the terminal primitive it spawns; the sandbox seam
;;;; lends CONFINEMENT and its policy owner lends the resolved policy; and the
;;;; agent vocabulary lends the owner a session belongs to.  The native service
;;;; protocol is USEd because this module defines one service whose ACTIVATE and
;;;; DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.terminal-bash
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:config-field-name
                #:config-schema-fields
                #:defconfig
                #:schema-array
                #:schema-const
                #:schema-default
                #:schema-string
                #:schema-validate)
  (:import-from #:eikonal.harness.native.terminal
                #:+terminals-service-name+
                #:+terminal-signals+
                #:terminal-signal-p
                #:terminal-backend
                #:terminal-backend-type
                #:terminal-backend-spawn
                #:terminal-register-backend
                #:terminal-has-owner-activity
                #:terminal-backend-spawn-spec-session-id
                #:terminal-backend-spawn-spec-owner
                #:terminal-backend-spawn-spec-type
                #:terminal-backend-spawn-spec-cwd
                #:terminal-backend-spawn-spec-signal
                #:terminal-backend-session
                #:terminal-backend-session-motd
                #:terminal-backend-session-pid
                #:terminal-backend-session-start-send
                #:terminal-backend-session-read
                #:terminal-backend-session-signal
                #:terminal-backend-session-status
                #:terminal-backend-session-close
                #:terminal-send-request-text
                #:terminal-send-request-submit
                #:terminal-send-request-signal
                #:terminal-send-operation
                #:terminal-send-operation-done
                #:terminal-send-operation-read-output
                #:terminal-send-operation-cancel
                #:terminal-send-operation-settled-p
                #:terminal-read-request-offset
                #:terminal-read-request-count
                #:terminal-send-result-viewport
                #:terminal-send-result-wait-reason
                #:terminal-send-result-session-status
                #:terminal-send-read-delta
                #:terminal-send-read-truncated
                #:terminal-backend-cleanup-error
                #:unimplemented-operation-error)
  (:import-from #:eikonal.harness.native.subprocess
                #:+subprocess-service-name+
                #:subprocess-spawn-terminal
                #:subprocess-terminal-handle
                #:subprocess-terminal-pid
                #:subprocess-terminal-output
                #:subprocess-terminal-done
                #:subprocess-terminal-write
                #:subprocess-terminal-inspect-foreground
                #:subprocess-terminal-signal-foreground
                #:subprocess-terminal-terminate
                #:spawn-terminal-spec-argv
                #:spawn-terminal-spec-cwd
                #:spawn-terminal-spec-env
                #:spawn-terminal-spec-rows
                #:spawn-terminal-spec-cols
                #:spawn-terminal-spec-terminal-type
                #:spawn-terminal-spec-grace-ms
                #:spawn-terminal-spec-signal)
  (:import-from #:eikonal.harness.native.sandbox
                #:+sandbox-service-name+
                #:sandbox-confine)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-override-of
                #:sandbox-policy-resolve
                #:sandbox-policy-default-mode)
  (:import-from #:eikonal.harness.native.session
                #:event-type
                #:event-data
                #:handle-event
                #:sandbox-mode-event-mode)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the native service
   #:terminal-bash-service
   #:make-terminal-bash-service
   #:terminal-bash-service-terminals
   #:terminal-bash-service-sandbox-policy
   #:terminal-bash-service-sandbox
   #:terminal-bash-service-subprocess
   #:terminal-bash-service-configuration
   #:terminal-bash-service-backend
   #:+terminal-bash-inject+
   #:terminal-bash-service-config

   ;; configuration
   #:+bash-dialect+
   #:+default-bash-shell+
   #:+default-bash-args+
   #:terminal-bash-config
   #:make-terminal-bash-config
   #:terminal-bash-config-backend-type
   #:terminal-bash-config-shell-dialect
   #:terminal-bash-config-shell-path
   #:terminal-bash-config-shell-args
   #:terminal-bash-config-rows
   #:terminal-bash-config-cols
   #:terminal-bash-config-scrollback-lines
   #:terminal-bash-config-scrollback-max-bytes
   #:terminal-bash-config-max-read-bytes
   #:terminal-bash-config-poll-interval-ms
   #:terminal-bash-config-exact-probe-after-ms
   #:terminal-bash-config-idle-silence-ms
   #:terminal-bash-config-handoff-grace-ms
   #:terminal-bash-config-timeout-ms
   #:terminal-bash-config-dispose-grace-ms
   #:+numeric-config-fields+
   #:safe-integer-p
   #:check-config
   #:resolve-config
   #:validate-config

   ;; the streaming sanitizer
   #:+prompt-marker-prefix+
   #:+controlled-prompt+
   #:sanitizer
   #:make-sanitizer
   #:sanitizer-push
   #:sanitizer-flush
   #:sanitized-chunk
   #:make-sanitized-chunk
   #:sanitized-chunk-text
   #:sanitized-chunk-prompt
   #:sanitized-chunk-prompt-tail
   #:sanitized-chunk-prompt-tail-p
   #:normalize-terminal-text

   ;; the narrow terminal-protocol responder
   #:protocol-responder
   #:make-protocol-responder
   #:protocol-responder-push
   #:protocol-responder-row
   #:protocol-responder-col

   ;; the bounded scrollback
   #:bounded-text-buffer
   #:make-bounded-text-buffer
   #:bounded-text-buffer-append
   #:bounded-text-buffer-snapshot
   #:bounded-text-buffer-consume
   #:bounded-text-buffer-truncated-p
   #:bounded-text-buffer-empty-p
   #:utf8-tail
   #:utf8-length
   #:utf8-length-of-char

   ;; the backend and its session
   #:bash-terminal-backend
   #:make-bash-terminal-backend
   #:backend-config
   #:backend-terminals
   #:backend-sandbox-policy
   #:backend-sandbox
   #:backend-subprocess
   #:backend-spawn-terminal
   #:backend-create-session
   #:child-environment
   #:spawn-argv
   #:local-pty-session
   #:make-local-pty-session
   #:pty-session-initialize
   #:pty-session-run-send
   #:pty-session-poll-step
   #:pty-session-settle-active
   #:pty-session-drain-protocol
   #:pty-session-protocol-work-pending-p
   #:pty-session-terminal
   #:pty-session-config
   #:pty-session-scrollback
   #:pty-session-sanitizer
   #:pty-session-protocol
   #:pty-session-active
   #:pty-session-status
   #:pty-session-prompt-seen
   #:pty-session-prompt-text-seen
   #:pty-session-prompt-tail
   #:pty-session-shell-pgid
   #:pty-session-initializing
   #:pty-session-closing
   #:pty-session-transport-failure
   #:pty-session-output-ended
   #:pty-session-on-data
   #:pty-session-on-transport-failure
   #:pty-session-append-output
   #:pty-session-close-emulator
   #:pty-session-read-page
   #:pty-session-now-ms
   #:send-operation-local
   #:operation-settle
   #:operation-fail
   #:operation-cancel-requested
   #:operation-started-at
   #:operation-output-buffer

   ;; the sandbox-mode fence
   #:ensure-sandbox-mode-fence
   #:*sandbox-mode-fence-states*

   ;; failures
   #:terminal-bash-error
   #:terminal-bash-error-code
   #:empty-backend-type-error
   #:empty-shell-path-error
   #:invalid-config-number-error
   #:invalid-config-number-error-name
   #:read-cap-exceeds-retention-error
   #:handoff-grace-below-poll-error
   #:sandbox-mode-fenced-error
   #:sandbox-mode-fenced-error-from-mode
   #:sandbox-mode-fenced-error-to-mode
   #:pty-sandbox-required-error
   #:pty-sandbox-required-error-mode
   #:pty-empty-argv-error
   #:pty-session-closing-error
   #:pty-session-exited-error
   #:pty-send-active-error
   #:pty-send-active-error-draining
   #:pty-send-aborted-error
   #:pty-read-offset-error
   #:pty-read-count-error
   #:pty-startup-exit-error
   #:pty-startup-timeout-error
   #:pty-cleanup-error
   #:pty-cleanup-error-reason
   #:pty-cleanup-error-cause))
