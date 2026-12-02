(defsystem "eikonal.harness.test-support.ptc-runtime-testkit"
  :description "Mount helper for the native PTC execution capability seam"
  :long-description
  "Mount helper for the native PTC execution seam: mounts a native runtime through the host and provides it under the consumer-visible key.  Shared by the seam's own suite, the native PTC tool-executor suite, and the tool-registry suite."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.ptc-runtime")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
