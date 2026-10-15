;;;; package.lisp --- package definition for the test suite
;;;;
;;;; A case drives the real provider against a scripted app-server over a crossed
;;;; pipe pair: the same frames a Codex binary would speak, so the wire, the run
;;;; lifecycle, and the observation rules are all exercised without the binary.

(defpackage #:dsh.subagent.subagent-codex/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.core.agent
                #:agent)
  (:import-from #:dsh.core.session
                #:+session-format-version+
                #:session-create)
  (:import-from #:dsh.jobs.jobs
                #:job-completion-await
                #:job-completion-settle
                #:make-job-completion)
  (:import-from #:dsh.sdk.protocol
                #:+empty-object+)
  (:import-from #:dsh.sdk.protocol
                #:json-object-field
                #:json-parse
                #:json-stringify)
  (:import-from #:dsh.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-run
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-name
                #:subagent-provider-prepare-continuable
                #:subagent-run-dispose
                #:subagent-run-result)
  (:import-from #:dsh.subagent.subagent-codex
                #:+codex-permission-modes+
                #:+config-schema+
                #:+default-dispose-grace-ms+
                #:+default-provider-name+
                #:apply-subagent-codex
                #:codex-app-server-argv
                #:codex-provider
                #:codex-run-failure
                #:codex-run-failure-cause
                #:codex-wire-collect-diagnostic
                #:codex-wire-collect-failure
                #:codex-wire-ended-before-terminal-p
                #:start-codex-run
                #:text-task
                #:validate-config)
  (:import-from #:dsh.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-stdin
                #:subprocess-handle-stdout
                #:subprocess-handle-terminate
                #:subprocess-handle-wait-for-exit)
  (:import-from #:dsh.util.json
                #:json-object-p)
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
