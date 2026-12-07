(defsystem "eikonal.harness.native.tool-todo.tests"
  :description "FiveAM suite for the native todo_write tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-todo/tests '#:run-tests)))
