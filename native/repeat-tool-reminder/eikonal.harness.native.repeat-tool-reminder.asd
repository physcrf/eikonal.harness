(defsystem "eikonal.harness.native.repeat-tool-reminder"
  :description "The advisory repeat-call guard as a native service"
  :long-description
  "P3 migration of guard/repeat-tool-reminder.  The chain table, canonicalization,
wildcard tracking, and the two reminders are unchanged; the wiring is a native
service whose listener capability arrives as a constructor argument."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.repeat-tool-reminder/tests"))))

(defsystem "eikonal.harness.native.repeat-tool-reminder/tests"
  :description "FiveAM suite for the native repeat-call guard"
  :depends-on ("eikonal.harness.native.repeat-tool-reminder"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.repeat-tool-reminder/tests '#:run-tests)))
