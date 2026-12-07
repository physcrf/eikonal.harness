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
