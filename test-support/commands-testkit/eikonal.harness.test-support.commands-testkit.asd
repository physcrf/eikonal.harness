(defsystem "eikonal.harness.test-support.commands-testkit"
  :description "Mount helper for the native command registry"
  :long-description
  "A suite that used to mount the ported command-runtime plugin mounts the native
command registry through the adapter instead, provided under the same consumer name."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.commands")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
