(defsystem "eikonal.harness.native.workspace"
  :description "The workspace family, folded into one system"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.json" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.native.service" "eikonal.harness.native.session" "eikonal.harness.native.agent" "eikonal.harness.native.llm" "eikonal.harness.native.fs" "eikonal.harness.util.workspace-path" "eikonal.harness.util.timeout" "eikonal.harness.native.session-projection" "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "workspace-package")
                             (:file "workspace-paths")
                             (:file "workspace-entity")
                             (:file "workspace-spec")
                             (:file "workspace-changes-package")
                             (:file "workspace-changes-numstat")
                             (:file "workspace-changes-paths")
                             (:file "working-directory-package")
                             (:file "working-directory-support")
                             (:file "working-directory-errors")
                             (:file "working-directory-projection")
                             (:file "working-directory-service")))))

;;;; RH2.6: the tests .asd for this directory folded into the source system.
(defsystem "eikonal.harness.native.workspace/tests"
  :description "FiveAM suite for the native workspace service"
  :depends-on ("eikonal.harness.native.workspace"
               "eikonal.harness.native.host"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.workspace-path"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.workspace/tests '#:run-tests)))

;;;; RH2.6: workspace-changes tests; the package lives in native/workspace/src, so this suite is a
;;;; secondary system of eikonal.harness.native.workspace.
(defsystem "eikonal.harness.native.workspace/workspace-changes/tests"
  :description "FiveAM test suite for the workspace-changes numstat parser"
  :depends-on ("eikonal.harness.native.workspace" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :components ((:module "workspace-changes"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.workspace-changes/tests '#:run-tests)))

;;;; RH2.6: working-directory tests; the package lives in native/workspace/src, so this suite is a
;;;; secondary system of eikonal.harness.native.workspace.
(defsystem "eikonal.harness.native.workspace/working-directory/tests"
  :description "FiveAM suite for the native working-directory service"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.workspace"

               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs"
               "eikonal.harness.test-support"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "working-directory"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "working-directory")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.working-directory/tests '#:run-tests)))
