(defsystem "eikonal.harness.native.tool-present"
  :description "The present tool as a native service"
  :long-description
  "P3 migration of deliverables/tool-present.  The tool definition, its validation,
and the staged-delivery recorder are unchanged; the tool registry, filesystem, and
agent registry are constructor-injected, and the staging table is per service
instance."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.fs"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-present/tests"))))

(defsystem "eikonal.harness.native.tool-present/tests"
  :description "FiveAM suite for the native present tool"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.tool-present"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support.agent-loop-testkit"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-present/tests '#:run-tests)))
