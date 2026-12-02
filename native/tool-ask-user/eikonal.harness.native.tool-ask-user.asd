(defsystem "eikonal.harness.native.tool-ask-user"
  :description "The ask_user_question tool as a native service"
  :long-description
  "The tool definition and the timed variant are unchanged; registration moves to
a native service whose registry, registration context, and user-questions seam
are injected."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.user-questions"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "timed")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-ask-user/tests"))))

(defsystem "eikonal.harness.native.tool-ask-user/tests"
  :description "FiveAM suite for the native ask_user_question tool"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.tool-ask-user"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tool-ask-user"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-ask-user/tests '#:run-tests)))
