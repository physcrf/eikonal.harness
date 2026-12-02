(defsystem "eikonal.harness.native.auto-review"
  :description "The auto-review authorization gate as a native service"
  :long-description
  "P3 migration of experimental/auto-review.  The fixed policy, the closed
risk/decision protocol, the source-role classification, the snapshot assembly,
and the `tools/pre-execute' gate are authored here.

The plugin tail becomes AUTO-REVIEW-SERVICE, a plain DEFINE-SERVICE class.  The
registration context, the LLM seam, the permission presets, the approval service,
the Session store, and the working-directory seam are constructor arguments, so
the gate and its reviewer never resolve a service through `cordis:context-get'.
CLASSIFY-RISK takes the LLM and working-directory instances rather than a
context.  ACTIVATE installs the pre-execute listener, the Auto-preset
registration, and the shutdown effect, keeping every disposer; DEACTIVATE runs
them in reverse.

The components load in the order PACKAGE, POLICY, DECISION, CLASSIFICATION,
ASSEMBLY, INTERCEPTOR."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "cordis"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.native.working-directory")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "policy")
                             (:file "decision")
                             (:file "classification")
                             (:file "assembly")
                             (:file "interceptor"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.auto-review/tests"))))

(defsystem "eikonal.harness.native.auto-review/tests"
  :description "FiveAM test suite for the native auto-review service"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.auto-review"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.permission-presets"
               "eikonal.harness.test-support.agent-loop-testkit"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.auto-review/tests '#:run-tests)))
