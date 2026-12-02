(defsystem "eikonal.harness.test-support.jobs-testkit"
  :description "Mount helper for the native job-registry seam"
  :long-description
  "Mount helper for the native job registry: mounts it through the host and provides the consumer-visible key.  The seam's own suite and consumer suites share the same wiring."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.jobs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
