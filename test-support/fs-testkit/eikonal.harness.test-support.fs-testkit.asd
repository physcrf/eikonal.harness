(defsystem "eikonal.harness.test-support.fs-testkit"
  :description "Mount helper for the native filesystem capability seam"
  :long-description
  "Mount helper for the native filesystem capability seam.  A suite mounts a native provider through the host and provides it under the consumer-visible service key; the helper is shared by the seam's own suite and by consumer fixtures that implement the seam in memory."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.fs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
