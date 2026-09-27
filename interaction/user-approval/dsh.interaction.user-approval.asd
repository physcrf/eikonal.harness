(defsystem "dsh.interaction.user-approval"
  :description "Common Lisp port of the harness approval capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-user-approval from TypeScript to Common Lisp.

The single owner of the deployment's approval policy and of the ask/outcome
audit pair: the request path applies the session policy before any answerer sees
the question, dispatches the composed answerers through the requesting agent's
own carrier, and logs both halves of the pair to the requesting session.  Before
each agent request the owner also contributes the current policy to the
cache-safe runtime-context snapshot.

`types.ts' has no runtime content and `invariant.ts' belongs to
`dsh-invariants', which this port records as not ported.  See src/index.lisp for
the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.llm.llm"
               "dsh.util.timeout"
               "dsh.util.crypto")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.interaction.user-approval/tests"))))

(defsystem "dsh.interaction.user-approval/tests"
  :description "FiveAM test suite for the approval capability seam port"
  :depends-on ("dsh.interaction.user-approval"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.core.system-prompt"
               "dsh.llm.llm"
               "dsh.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "approval"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.interaction.user-approval/tests '#:run-tests)))
