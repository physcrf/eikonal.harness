(defsystem "eikonal.harness.native.web-fetch-http.tests"
  :description "FiveAM suite for the native public HTTP(S) fetch provider"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"

               "eikonal.harness.native.web"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.web-fetch-http/tests '#:run-tests)))
