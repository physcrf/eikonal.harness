(defsystem "eikonal.harness.test-support.settings-testkit"
  :description "Mount helper for the native user-settings seam"
  :long-description
  "Mount helper for the native settings service: mounts it through the host and provides the consumer-visible key every consumer already resolves.  The helper also carries the in-memory provider the consumer suites share, so the service's constructor arguments and provide mapping live in one place."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.settings")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
