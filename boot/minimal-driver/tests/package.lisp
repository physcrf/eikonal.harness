;;;; package.lisp --- test package
;;;;
;;;; The module under test is imported by name, so a case reads START, STOP, and
;;;; the server accessors unqualified.  The LLM vocabulary stays imported rather
;;;; than used: the turn case drives a scripted adapter, which is one class and
;;;; one method, and the message readers it asserts on are a handful of names.
;;;; CORDIS and the JSON reader stay qualified, because they are the framework
;;;; and the wire rather than the module's own vocabulary.

(defpackage #:eikonal.harness.boot.minimal-driver/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.boot.minimal-driver
                #:main
                #:parse-options
                #:repl
                #:start)
  (:import-from #:eikonal.harness.boot.app-boot
                #:inactive-entries)
  (:import-from #:cordis-timer
                #:timer)
  (:import-from #:eikonal.harness.llm.deepseek-llm-api-extensions
                #:deepseek-llm-api-extensions)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+)
  (:import-from #:eikonal.harness.core.agent-loop
                #:+agent-loop-service-name+)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+)
  (:import-from #:eikonal.harness.llm.llm
                #:llm)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+)
  (:import-from #:eikonal.harness.terminal.terminal
                #:+terminals-service-name+)
  (:import-from #:eikonal.harness.llm.llm
                #:adapter-stream
                #:+empty-response-code+
                #:content-block-text
                #:content-block-type
                #:llm-adapter
                #:llm-register-adapter
                #:message-content
                #:message-role)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-parse
                #:json-stringify)
  (:export #:run-tests))
