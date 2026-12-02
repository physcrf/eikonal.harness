(defsystem "eikonal.harness.test-support.commands-testkit"
  :description "Mount helper for the native command registry"
  :long-description
  "Mount helper for the native command registry: a suite mounts the registry through the host and provides it under the consumer-visible name."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.attachment"
               "eikonal.harness.native.commands")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
