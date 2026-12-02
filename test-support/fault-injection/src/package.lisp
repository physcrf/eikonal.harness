;;;; package.lisp --- the shared fault-injection fixture's vocabulary
;;;;
;;;; A fixture here owns the five faults P4's roadmap names — provider 500, JSONL
;;;; corruption, PTY disconnect, disk-full, and budget exhaustion — and the doubles
;;;; that produce them.  The doubles speak the production protocol (an LLM adapter, the
;;;; JSONL storage protocol, the subprocess terminal handle), so a test drives
;;;; the real service boundary rather than a parallel fake.

(defpackage #:eikonal.harness.test-support.fault-injection
  (:use #:cl)
  (:import-from #:eikonal.harness.native.llm
                #:llm-adapter
                #:adapter-provider-info
                #:adapter-stream
                #:make-llm-error
                #:llm-register-adapter)
  (:import-from #:eikonal.harness.native.host
                #:make-context)
  (:import-from #:eikonal.harness.native.subprocess
                #:subprocess-terminal-handle
                #:subprocess-terminal-write
                #:subprocess-terminal-done)
  (:import-from #:eikonal.harness.native.terminal-bash
                #:pty-session-exited-error)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+)
  (:import-from #:eikonal.harness.native.session-persistence-jsonl
                #:make-jsonl-session-persistence
                #:make-jsonl-session-handle
                #:jsonl-storage-persist-batch
                #:jsonl-storage-persist-header
                #:jsonl-storage-truncate-torn-tail
                #:jsonl-storage-resolve-current-log
                #:jsonl-storage-read-stored-log
                #:jsonl-storage-has-pending-session
                #:jsonl-storage-acquire-write-lease
                #:jsonl-storage-release-handle
                #:jsonl-session-persistence-root
                #:jsonl-session-persistence-compression
                #:log-path
                #:committed-event-error)
  (:export
   ;; the fault registry
   #:fault-injection
   #:make-fault-injection
   #:fault-injection-provider-status
   #:fault-injection-provider-attempts
   #:fault-injection-jsonl-corruption
   #:fault-injection-token-budget-exhausted-p
   #:fault-injection-pty-disconnected-p
   #:fault-injection-pty-write-attempts
   #:fault-injection-disk-full-writes
   #:fault-injection-disk-full-signals
   #:inject-provider-failure
   #:clear-provider-failure
   #:inject-jsonl-corruption
   #:inject-pty-disconnect
   #:reconnect-pty
   #:inject-disk-full
   #:inject-token-budget-exhaustion
   ;; the LLM adapter double
   #:make-provider-failing-adapter
   #:fault-request
   #:+fault-provider+
   #:+fault-model+
   ;; the JSONL backend fixture and the storage double
   #:make-jsonl-fixture
   #:jsonl-fixture-root
   #:jsonl-fixture-context
   #:jsonl-fixture-backend
   #:dispose-jsonl-fixture
   #:make-fault-storage
   #:fault-storage-events
   #:fault-storage-refused-p
   #:fault-header
   #:fault-turn-start
   #:fault-turn-end
   #:fault-log
   #:fault-second-turn
   #:corrupt-jsonl-log
   #:corrupt-jsonl-file
   ;; the PTY double
   #:make-fault-pty
   #:fault-pty-reconnect
   #:fault-pty-disconnect))
