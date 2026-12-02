(defsystem "eikonal.harness.test-support.subprocess-testkit"
  :description "Mount helper for the native local subprocess backend"
  :long-description
  "Mount helper for the native local subprocess backend: mounts the provider through the host under the seam's own `subprocess' key.  Shared by the backend's own suite and by the executor, tool, terminal, and discovery suites that spawn real processes."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.subprocess")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
