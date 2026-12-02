(defsystem "eikonal.harness.native.tool-working-directory"
  :description "The working-directory tool as a native service"
  :long-description
  "P3 migration of session/tool-working-directory.  Registration moves to a native
service (registry, registration context, and the working-directory service injected);
the tool body and its wire contract are unchanged."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-working-directory/tests"))))

(defsystem "eikonal.harness.native.tool-working-directory/tests"
  :description "FiveAM suite for the native working-directory tool"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.tool-working-directory"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-working-directory/tests '#:run-tests)))
