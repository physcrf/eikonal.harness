(defsystem "eikonal.harness.test-support.session-testkit"
  :description "Mount helper for the native session store"
  :long-description
  "Mount helper for the native session store: mounts the instance the store's own constructor builds and provides it under the consumer-visible key, so a test's `host-service' read and protocol calls meet the same object the tree's row provides."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"

               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
