(defsystem "eikonal.harness.native.spill"
  :description "The spill family, folded into one system"
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service" "alexandria" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.util.crypto" "eikonal.harness.native.fs" "eikonal.harness.util.output-retention" "eikonal.harness.native.llm" "eikonal.harness.native.token-meter" "eikonal.harness.native.session" "eikonal.harness.native.agent" "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "spill-package")
                             (:file "spill-errors")
                             (:file "spill-spill")
                             (:file "spill-local-package")
                             (:file "spill-local-store")
                             (:file "spill-local-cleanup")
                             (:file "spill-local-index")
                             (:file "spill-policy-package")
                             (:file "spill-policy-notice")
                             (:file "spill-policy-retention")
                             (:file "spill-policy-index")))))

;;;; RH2.6: spill-local tests; the package lives in native/spill/src, so this suite is a
;;;; secondary system of eikonal.harness.native.spill.
(defsystem "eikonal.harness.native.spill/spill-local/tests"
  :description "FiveAM suite for the native local spill backend"
  :depends-on ("eikonal.harness.native.spill"

               "eikonal.harness.native.spill"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "spill-local"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "store")
                                           (:file "cleanup")
                                           (:file "service")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.spill-local/tests '#:run-tests)))

;;;; RH2.6: spill-policy tests; the package lives in native/spill/src, so this suite is a
;;;; secondary system of eikonal.harness.native.spill.
(defsystem "eikonal.harness.native.spill/spill-policy/tests"
  :description "FiveAM test suite for the native spill policy service"
  :depends-on ("eikonal.harness.native.spill"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "spill-policy"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "notice")
                                           (:file "retention")
                                           (:file "index")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.spill-policy/tests '#:run-tests)))
