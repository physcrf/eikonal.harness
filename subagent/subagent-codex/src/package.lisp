;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with three source files: `index.ts' registers the
;;;; provider plugin, `run.ts' owns one child's lifecycle, and `wire.ts' speaks the
;;;; Codex app-server protocol.  A Common Lisp package has no subpath exports, so
;;;; everything is exported from here.
;;;;
;;;; `CORDIS' stays qualified: what the files reach for is the framework itself,
;;;; which reads better spelled out at the few sites that use it.

(defpackage #:eikonal.harness.subagent.subagent-codex
  (:use #:cl)
  (:import-from #:eikonal.harness.jobs.jobs
                #:job-completion-await
                #:job-completion-fail
                #:job-completion-settle
                #:make-job-completion)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-cwd)
  (:import-from #:eikonal.harness.llm.llm
                #:content-block-text
                #:content-block-type)
  (:import-from #:eikonal.harness.sdk.protocol
                #:json-rpc-line-transport
                #:json-rpc-line-transport-close
                #:json-rpc-line-transport-flush
                #:json-rpc-line-transport-join
                #:json-rpc-line-transport-notify
                #:json-rpc-line-transport-on-notification
                #:json-rpc-line-transport-on-request
                #:json-rpc-line-transport-request
                #:json-rpc-line-transport-start
                #:make-json-rpc-line-transport)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:assert-positive-finite
                #:make-subagent-provider
                #:make-subagent-result
                #:no-start-capabilities
                #:resolve-child-cwd
                #:settle-run-result
                #:subagent-run-id
                #:subagent-runtime-register-provider
                #:subprocess-run-handle)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:spawn-spec-argv
                #:spawn-spec-cwd
                #:spawn-spec-env
                #:spawn-spec-grace-ms
                #:spawn-spec-signal
                #:spawn-spec-stdio
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-stdin
                #:subprocess-handle-stdout
                #:subprocess-handle-terminate
                #:subprocess-handle-wait-for-exit
                #:subprocess-resolve-executable
                #:subprocess-spawn)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-listen
                #:abort-signal-reason
                #:deadline-dispose
                #:deadline-signal
                #:make-abort-signal
                #:make-deadline)
  (:export
   ;; wire.ts
   #:+codex-permission-modes+
   #:+default-codex-permission-mode+
   #:codex-app-server-wire
   #:make-codex-wire-peer
   #:make-codex-app-server-wire
   #:make-codex-app-server-wire-over-peer
   #:codex-wire-start
   #:codex-wire-initialize
   #:codex-wire-start-thread
   #:codex-wire-run-turn
   #:codex-wire-interrupt
   #:codex-wire-collect-output
   #:codex-wire-collect-diagnostic
   #:codex-wire-collect-failure
   #:codex-wire-ended-before-terminal-p
   #:codex-wire-close
   #:codex-wire-join

   ;; run.ts
   #:+default-dispose-grace-ms+
   #:codex-failure-facts
   #:make-codex-failure-facts
   #:codex-failure-facts-stage
   #:codex-failure-facts-category
   #:codex-failure-facts-http-status
   #:codex-failure-facts-outcome
   #:codex-run-failure
   #:codex-run-failure-facts
   #:codex-startup-failure
   #:codex-app-server-argv
   #:text-task
   #:dispose-codex-child
   #:start-codex-run

   ;; index.ts
   #:+default-provider-name+
   #:+config-schema+
   #:validate-config
   #:codex-provider
   #:apply-subagent-codex
   #:subagent-codex))
