;;;; package.lisp --- package definition for the test suite
;;;;
;;;; A case drives the real provider through a scripted protocol peer: the same
;;;; frames a Codex binary would speak, so the wire, the run lifecycle, and the
;;;; observation rules are all exercised without the binary.  One case keeps the
;;;; crossed pipe pair and a scripted app-server thread, so the production peer
;;;; over real streams stays covered too.

(defpackage #:eikonal.harness.subagent.subagent-codex/tests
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
  (:import-from #:eikonal.harness.sdk.protocol
                #:+empty-object+)
  (:import-from #:eikonal.harness.sdk.protocol
                #:json-object-field
                #:json-parse
                #:json-stringify)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-run
                #:subagent-provider-capabilities
                #:subagent-provider-inherits-parent-context-p
                #:subagent-provider-name
                #:subagent-provider-prepare-continuable
                #:subagent-run-dispose
                #:subagent-run-result)
  (:import-from #:eikonal.harness.subagent.subagent-codex
                #:+codex-permission-modes+
                #:+config-schema+
                #:+default-dispose-grace-ms+
                #:+default-provider-name+
                #:apply-subagent-codex
                #:codex-app-server-argv
                #:codex-failure-facts-category
                #:codex-failure-facts-http-status
                #:codex-provider
                #:codex-run-failure
                #:codex-run-failure-cause
                #:codex-wire-close
                #:codex-wire-collect-diagnostic
                #:codex-wire-collect-failure
                #:codex-wire-ended-before-terminal-p
                #:codex-wire-initialize
                #:codex-wire-interrupt
                #:codex-wire-run-turn
                #:codex-wire-start
                #:codex-wire-start-thread
                #:make-codex-app-server-wire-over-peer
                #:start-codex-run
                #:text-task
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
                #:json-object-p)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
