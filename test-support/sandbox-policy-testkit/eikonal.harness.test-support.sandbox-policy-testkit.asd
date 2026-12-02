(defsystem "eikonal.harness.test-support.sandbox-policy-testkit"
  :description "Mount helper for the native sandbox policy service"
  :long-description
  "Mount helper for the native sandbox policy: discovers the projection registry and the optional prompt registry already mounted in the tree, constructs the service from those instances, and answers the instance and its mounting fiber."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
