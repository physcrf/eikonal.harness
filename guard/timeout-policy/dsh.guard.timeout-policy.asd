(defsystem "dsh.guard.timeout-policy"
  :description "Common Lisp port of the harness cooperative tool-call timeout enforcer"
  :long-description
  "Port of @deepseek-ai/dsh-tool-call-timeout-policy from TypeScript to Common
Lisp.

A `tools/execute' wrapper that reads the executing tool's declared `timeout-ms'
budget, arms that deadline on the signal the tool body receives, and replaces the
result with the structured TOOL_TIMEOUT failure when its own timer fired first.
The signal only notifies, exactly as the original's cooperative contract says: the
tool is expected to watch it and reach quiescence on its own, and the wrapper never
races or abandons the body.

See src/index.lisp for the deviations, chief among them the deadline's duration
being converted from milliseconds at this one boundary and the wrapper-authored
result retaining the literal `ToolTimeoutError' name.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.core.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.guard.timeout-policy/tests"))))

(defsystem "dsh.guard.timeout-policy/tests"
  :description "FiveAM test suite for the cooperative tool-call timeout enforcer port"
  :depends-on ("dsh.guard.timeout-policy"
               "cordis"
               "dsh.util.json"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.tools"
               "dsh.core.system-prompt"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.guard.timeout-policy/tests '#:run-tests)))
