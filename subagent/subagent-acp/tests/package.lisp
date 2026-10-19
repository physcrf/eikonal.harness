;;;; package.lisp --- package definition for the test suite
;;;;
;;;; A case drives the real provider over a *scripted ACP peer*: the protocol
;;;; connection is the seam `:CONNECT' exists for, so the whole run — handshake,
;;;; session, prompt, permission answers, cancellation, disposal — is exercised
;;;; synchronously, with no pipes, no child process, and no reader threads.

(defpackage #:eikonal.harness.subagent.subagent-acp/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.core.agent
                #:agent)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:session-create)
  (:import-from #:eikonal.harness.jobs.jobs
                #:job-completion-await
                #:job-completion-settle
                #:make-job-completion)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-provider
                #:subagent-run-dispose
                #:subagent-run-result)
  (:import-from #:eikonal.harness.subagent.subagent-acp
                #:+acp-method-initialize+
                #:+acp-method-request-permission+
                #:+acp-method-session-cancel+
                #:+acp-method-session-new+
                #:+acp-method-session-prompt+
                #:+acp-method-session-update+
                #:+acp-protocol-version+
                #:+default-dispose-eof-grace-ms+
                #:+default-dispose-grace-ms+
                #:+default-provider-name+
                #:acp-content-text
                #:acp-stop-reason
                #:acp-run-failure
                #:acp-run-failure-cause
                #:acp-tool-kind
                #:apply-subagent-acp
                #:diagnostic-text
                #:failure-diagnostic
                #:make-acp-failure-facts
                #:permission-diagnostic
                #:start-acp-run
                #:terminal-failure
                #:to-acp-prompt
                #:validate-config)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-stdin
                #:subprocess-handle-stdout
                #:subprocess-handle-terminate
                #:subprocess-handle-wait-for-exit)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
