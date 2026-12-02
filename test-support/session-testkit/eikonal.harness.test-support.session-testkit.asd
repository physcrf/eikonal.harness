(defsystem "eikonal.harness.test-support.session-testkit"
  :description "Mount helper for the native session store"
  :long-description
  "A suite that used to mount the Cordis `session-store' plugin mounts the native
store through the compat adapter instead, provided under the consumer-visible
service key.  The helper mounts the instance the store's own constructor builds,
so a test's `context-get' and protocol calls meet the same object the tree's row
provides."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
