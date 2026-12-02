(defsystem "eikonal.harness.test-support.web-testkit"
  :description "Mount helper for the native web capability seam"
  :long-description
  "Mount helper for the native web service: mounts it through the host under the consumer-visible name.  Shared by the web tools and both provider suites, so the seam's constructor arguments live in one place."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.web")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
