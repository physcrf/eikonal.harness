(defsystem "eikonal.harness.native.tool-ask-user.tests"
  :description "FiveAM suite for the native ask_user_question tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-ask-user"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-ask-user/tests '#:run-tests)))
