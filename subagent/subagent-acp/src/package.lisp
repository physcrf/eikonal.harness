;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with two source files: `index.ts' registers the
;;;; provider plugin and `run.ts' owns one child's lifecycle.  A Common Lisp
;;;; package has no subpath exports, so both are exported from here.
;;;;
;;;; The protocol layer lives in `acp.lisp'.  Upstream speaks ACP through
;;;; `@agentclientprotocol/sdk', an external npm package that provides three
;;;; things this port replaces: the method-name table, a newline-delimited stream
;;;; wrapper, and the bidirectional dispatch shell.  `eikonal.harness.sdk.protocol' is already
;;;; that transport — a line-delimited JSON-RPC endpoint with both a request and a
;;;; notification face — so the port carries its own thin ACP vocabulary instead
;;;; of an external SDK (see the acp file header).
;;;;
;;;; `CORDIS' stays qualified: what the files reach for is the framework itself,
;;;; which reads better spelled out at the few sites that use it.

(defpackage #:eikonal.harness.subagent.subagent-acp
  (:use #:cl)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-cwd)
  (:import-from #:eikonal.harness.jobs.jobs
                #:job-completion-await
                #:job-completion-fail
                #:job-completion-settle
                #:make-job-completion)
  (:import-from #:eikonal.harness.llm.llm
                #:content-block-text
                #:content-block-type)
  (:import-from #:eikonal.harness.sdk.protocol
                #:json-rpc-line-transport
                #:json-rpc-line-transport-close
                #:json-rpc-line-transport-join
                #:json-rpc-line-transport-notify
                #:json-rpc-line-transport-on-notification
                #:json-rpc-line-transport-on-request
                #:json-rpc-line-transport-request
                #:json-rpc-line-transport-start
                #:make-json-rpc-line-transport)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:assistant-output-fold-collect
                #:assistant-output-fold-push-text
                #:make-assistant-output-fold
                #:make-subagent-provider
                #:make-subagent-result
                #:no-start-capabilities
                #:resolve-child-cwd
                #:settle-run-result
                #:subagent-run-id
                #:subagent-runtime-register-provider
                #:subprocess-run-handle
                #:validate-configured-cwd)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:spawn-spec-cwd
                #:spawn-spec-env
                #:spawn-spec-grace-ms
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
   ;; acp.lisp: the vocabulary and the peer seam
   #:+acp-protocol-version+
   #:+acp-method-initialize+
   #:+acp-method-session-new+
   #:+acp-method-session-prompt+
   #:+acp-method-session-cancel+
   #:+acp-method-session-update+
   #:+acp-method-request-permission+
   #:+acp-stop-reasons+
   #:+acp-tool-kinds+
   #:+acp-allow-option-kinds+
   #:acp-connection
   #:make-acp-connection
   #:acp-connection-start
   #:acp-connection-close
   #:acp-connection-join
   #:acp-request
   #:acp-notify
   #:acp-on-update
   #:acp-on-permission
   #:json-rpc-acp-peer
   #:acp-tool-kind
   #:acp-content-text
   #:to-acp-prompt

   ;; run.ts
   #:+default-dispose-eof-grace-ms+
   #:+default-dispose-grace-ms+
   #:acp-failure-facts
   #:make-acp-failure-facts
   #:acp-failure-facts-stage
   #:acp-failure-facts-category
   #:acp-failure-facts-stop-reason
   #:acp-failure-facts-outcome
   #:acp-run-failure
   #:acp-run-failure-facts
   #:acp-run-failure-cause
   #:acp-configuration-failure
   #:acp-stop-reason
   #:permission-diagnostic
   #:failure-diagnostic
   #:diagnostic-text
   #:dispose-acp-child
   #:start-acp-run

   ;; index.ts
   #:+default-provider-name+
   #:+config-schema+
   #:validate-config
   #:acp-provider
   #:apply-subagent-acp
   #:subagent-acp))
