(defsystem "dsh.core.agent-tool-presentation"
  :description "Common Lisp port of the harness agent-plane tool presentation selector"
  :long-description
  "Port of @deepseek-ai/dsh-agent-tool-presentation from TypeScript to Common Lisp.

The row an agent preset carries to pick the form of its tools the model sees:
`native' sends every visible schema, `ptc' sends only `run_code' plus a generated
SDK, and `both' sends both.  What it owns is the PRESENTATION, declared for the
mounting scope rather than for a session, so one PTC-mode preset runs beside
native ones in a single process.

The plugin injects `tools' and nothing more: a `native' row must mount where no
PTC runtime is composed, so the mode-dependent wait for `ptc-runtime' is declared
inside the body.  The mode vocabulary, the presentation entry point, and the two
service names are all re-used from the packages that own them."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.tools"
               "dsh.ptc-runtime.ptc-runtime")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.core.agent-tool-presentation/tests"))))

(defsystem "dsh.core.agent-tool-presentation/tests"
  :description "FiveAM test suite for the agent-plane tool presentation selector port"
  :depends-on ("dsh.core.agent-tool-presentation"
               "dsh.core.tools"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.core.agent"
               "dsh.core.session"
               "dsh.util.json"
               "dsh.ptc-runtime.ptc-runtime"
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "presentation"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.core.agent-tool-presentation/tests '#:run-tests)))