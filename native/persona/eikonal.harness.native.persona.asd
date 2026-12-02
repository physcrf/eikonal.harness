(defsystem "eikonal.harness.native.persona"
  :description "The persona row as a native service"
  :long-description
  "P3 migration of preset/persona.  The two prompt sections and the runtime-context
suppression are unchanged; the prompt registry is injected and the sections'
disposers are withdrawn on deactivate."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.persona/tests"))))

(defsystem "eikonal.harness.native.persona/tests"
  :description "FiveAM suite for the native persona row"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.persona"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "persona"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.persona/tests '#:run-tests)))
