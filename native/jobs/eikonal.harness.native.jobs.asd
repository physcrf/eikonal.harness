(defsystem "eikonal.harness.native.jobs"
  :description "The jobs family, folded into one system"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.service" "eikonal.harness.util.threads" "eikonal.harness.native.host" "eikonal.harness.native.config" "cosmokit" "eikonal.harness.core.scope" "eikonal.harness.native.agent" "eikonal.harness.native.session" "eikonal.harness.util.crypto" "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "jobs-package")
                             (:file "jobs-errors")
                             (:file "jobs-vocabulary")
                             (:file "jobs-archive-admission")
                             (:file "jobs-completion")
                             (:file "jobs-events")
                             (:file "jobs-index")
                             (:file "jobs-local-package")
                             (:file "jobs-local-errors")
                             (:file "jobs-local-config")
                             (:file "jobs-local-ring")
                             (:file "jobs-local-index")))))

;;;; RH2.6: the tests .asd for this directory folded into the source system.
(defsystem "eikonal.harness.native.jobs/tests"
  :description "FiveAM suite for the native background-job registry seam"
  :depends-on ("eikonal.harness.native.jobs"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "events"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.jobs/tests '#:run-tests)))

;;;; RH2.6: jobs-local tests; the package lives in native/jobs/src, so this suite is a
;;;; secondary system of eikonal.harness.native.jobs.
(defsystem "eikonal.harness.native.jobs/jobs-local/tests"
  :description "FiveAM suite for the native process-local job registry"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs"

               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "jobs-local"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "jobs")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.jobs-local/tests '#:run-tests)))
