;;;; package.lisp --- the fault-injection suite's package

(defpackage #:eikonal.harness.test-support.fault-injection/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.test-support.fault-injection)
  (:import-from #:eikonal.harness.util.test-support
                #:define-test-runner)
  ;; the host boundary the PTY case recovers through
  (:import-from #:eikonal.harness.native.host
                #:make-context
                #:mount-tree
                #:tree-entries
                #:entry-id
                #:entry-state
                #:entry-mount-failed
                #:entry-mount-failed-name
                #:entry-mount-failed-failure
                #:service-activation-failed
                #:service-activation-failed-cause
                #:define-service
                #:define-hosted-service
                #:retry-service
                #:skip-service
                #:abort-start
                #:activate)
  ;; the LLM boundary
  (:import-from #:eikonal.harness.native.llm
                #:llm-register-adapter
                #:llm-stream
                #:provider-request-failed
                #:provider-request-failed-failure
                #:retry-model-request
                #:use-fallback-chunks)
  ;; the agent loop's token-budget boundary
  (:import-from #:eikonal.harness.native.agent
                #:agent-followup
                #:agent-session)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:encode-message)
  (:import-from #:eikonal.harness.native.session
                #:session-events
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness.create)
  ;; the JSONL boundary
  (:import-from #:eikonal.harness.native.session-persistence
                #:session-persistence-create
                #:session-persistence-open
                #:session-persistence-corruption-error
                #:session-persistence-corruption-error-cause
                #:session-handle-append
                #:session-handle-close
                #:session-handle-read
                #:session-handle-read-result-events)
  (:import-from #:eikonal.harness.native.session-persistence-jsonl
                #:jsonl-disk-full-error
                #:jsonl-append-failed-error-errno
                #:jsonl-append-aborted-error
                #:jsonl-append-aborted-error-cause
                #:session-log-corruption-error
                #:committed-event-error
                #:retry-append
                #:abort-append
                #:make-jsonl-session-handle
                #:log-path
                #:jsonl-session-persistence-root)
  (:import-from #:eikonal.harness.native.subprocess
                #:subprocess-terminal-write)
  (:import-from #:eikonal.harness.native.terminal-bash
                #:pty-session-exited-error)
  (:export #:run-tests))
