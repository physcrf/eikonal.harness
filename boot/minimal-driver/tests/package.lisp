;;;; package.lisp --- test package
;;;;
;;;; The module under test is imported by name, so a case reads START, STOP, and
;;;; the server accessors unqualified.  The LLM vocabulary stays imported rather
;;;; than used: the turn case drives a scripted adapter, which is one class and
;;;; one method, and the message readers it asserts on are a handful of names.
;;;; CORDIS and the JSON reader stay qualified, because they are the framework
;;;; and the wire rather than the module's own vocabulary.

(defpackage #:dsh.boot.minimal-driver/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.boot.minimal-driver
                #:main
                #:parse-options
                #:repl
                #:start)
  (:import-from #:dsh.boot.app-boot
                #:inactive-entries)
  (:import-from #:cordis-timer
                #:timer)
  (:import-from #:dsh.llm.deepseek-llm-api-extensions
                #:deepseek-llm-api-extensions)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+)
  (:import-from #:dsh.core.agent-loop
                #:+agent-loop-service-name+)
  (:import-from #:dsh.core.session
                #:+sessions-service-name+)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+)
  (:import-from #:dsh.llm.llm
                #:llm)
  (:import-from #:dsh.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+)
  (:import-from #:dsh.subprocess.subprocess
                #:+subprocess-service-name+)
  (:import-from #:dsh.terminal.terminal
                #:+terminals-service-name+)
  (:import-from #:dsh.llm.llm
                #:adapter-stream
                #:+empty-response-code+
                #:content-block-content
                #:content-block-text
                #:content-block-type
                #:llm-adapter
                #:llm-register-adapter
                #:message-content)
  (:import-from #:dsh.util.json
                #:json-object-field
                #:json-parse
                #:json-stringify)
  (:export #:run-tests))
