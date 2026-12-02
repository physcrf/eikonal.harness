(defsystem "eikonal.harness.test-support.shell-testkit"
  :description "Mount helper for the native bash execution capability seam"
  :long-description
  "Mount helper for the native shell execution seam: mounts a native executor through the host and provides it under the consumer-visible service key.  Shared by the seam's own suite and by consumer fixtures that implement the seam in memory."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.shell")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
