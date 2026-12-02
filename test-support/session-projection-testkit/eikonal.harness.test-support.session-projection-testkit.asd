(defsystem "eikonal.harness.test-support.session-projection-testkit"
  :description "Mount helper for the native session-projection registry"
  :long-description
  "Mount helper for the native session-projection registry: mounts it through the host and provides it under the consumer-visible name."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
