;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `types.ts' carries the vocabulary and one condition class, and
;;;; `index.ts' carries the registry, the identity brand, and the error codes.
;;;; `index.ts' re-exports `types.ts', so the module is one namespace.
;;;;
;;;; The native service protocol is USEd because TERMINAL-SESSION-SERVICE is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.AGENT is imported rather than used.  A session's owner
;;;; is an AGENT and the registry reads two of its members, but this module is a
;;;; consumer of that vocabulary and not an extension of it, which is the reading
;;;; EIKONAL.HARNESS.NATIVE.SUBPROCESS-LOCAL settled on for the same reason.  The
;;;; cancellation signal is imported the same way: a spawn reads it, so the
;;;; dependency is real rather than the docstring-only one the subprocess seam
;;;; keeps.

(defpackage #:eikonal.harness.native.terminal
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-registry-get)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the service and its members
   #:+terminals-service-name+
   #:terminal-session-service
   #:make-terminal-session-service
   #:terminal-session-service-agents
   #:terminal-session-service-disposers
   #:terminal-register-backend
   #:terminal-list-backends
   #:terminal-spawn
   #:terminal-has-owner-activity
   #:terminal-start-send
   #:terminal-read
   #:terminal-signal
   #:terminal-kill
   #:terminal-list

   ;; one spawn request
   #:terminal-spawn-request-type
   #:terminal-spawn-request-name
   #:terminal-spawn-request-cwd
   #:terminal-backend-spawn-spec-session-id
   #:terminal-backend-spawn-spec-owner
   #:terminal-backend-spawn-spec-type
   #:terminal-backend-spawn-spec-name
   #:terminal-backend-spawn-spec-cwd
   #:terminal-backend-spawn-spec-signal

   ;; a replaceable provider
   #:terminal-backend
   #:terminal-backend-type
   #:terminal-backend-spawn

   ;; a backend-owned live session
   #:terminal-backend-session
   #:terminal-backend-session-motd
   #:terminal-backend-session-pid
   #:terminal-backend-session-start-send
   #:terminal-backend-session-read
   #:terminal-backend-session-signal
   #:terminal-backend-session-status
   #:terminal-backend-session-close

   ;; one line-oriented interaction
   #:terminal-send-request-text
   #:terminal-send-request-submit
   #:terminal-send-request-signal
   #:terminal-send-operation
   #:terminal-send-operation-done
   #:terminal-send-operation-read-output
   #:terminal-send-operation-cancel
   #:terminal-send-operation-settled-p
   #:terminal-send-read-delta
   #:terminal-send-read-truncated
   #:terminal-send-result-viewport
   #:terminal-send-result-wait-reason
   #:terminal-send-result-session-status
   #:terminal-send-result-truncated
   #:+terminal-wait-reasons+
   #:terminal-wait-reason-p

   ;; one backward scrollback page
   #:terminal-read-request-offset
   #:terminal-read-request-count
   #:terminal-read-result-text
   #:terminal-read-result-total-lines
   #:terminal-read-result-line-begin
   #:terminal-read-result-line-end
   #:terminal-read-result-truncated

   ;; the allowed signals
   #:+terminal-signals+
   #:terminal-signal-p
   #:terminal-signal-result-delivered
   #:terminal-signal-result-target-pgid

   ;; owner-visible summaries
   #:terminal-session-snapshot-session-id
   #:terminal-session-snapshot-name
   #:terminal-session-snapshot-type
   #:terminal-session-snapshot-pid
   #:terminal-session-snapshot-status
   #:terminal-spawn-result-motd

   ;; failures
   #:terminal-error
   #:terminal-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation
   #:duplicate-backend-error
   #:duplicate-backend-error-type
   #:duplicate-name-error
   #:duplicate-name-error-name
   #:foreign-session-error
   #:foreign-session-error-id
   #:no-backend-error
   #:no-backend-error-type
   #:no-session-error
   #:no-session-error-id
   #:owner-not-live-error
   #:owner-not-live-error-id
   #:send-active-error
   #:send-active-error-id
   #:service-disposing-error
   #:session-closing-error
   #:session-closing-error-id
   #:empty-terminal-backend-type-error
   #:empty-terminal-session-name-error
   #:terminal-backend-cleanup-error
   #:terminal-backend-cleanup-error-spawn-error
   #:terminal-backend-cleanup-error-cleanup-error
   #:terminal-spawn-rollback-error
   #:terminal-pending-rollback-error
   #:terminal-lifecycle-error
   #:terminal-close-error
   #:terminal-aggregate-error-failures))
