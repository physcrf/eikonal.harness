(defsystem "eikonal.harness.interaction.user-approval"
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
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.interaction.user-approval/tests"))))

(defsystem "eikonal.harness.interaction.user-approval/tests"
  :description "FiveAM test suite for the approval capability seam port"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.interaction.user-approval"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.session-projection"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "approval"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.interaction.user-approval/tests '#:run-tests)))
