(defsystem "eikonal.harness.test-support.subprocess-testkit"
  :description "Mount helper for the native local subprocess backend"
  :long-description
  "A suite that used to mount the Cordis plugin `local-subprocess-runtime' mounts
the native provider through the adapter instead, provided under the seam's own
`subprocess' key.  The helper is shared by the backend's own suite and by the
executor, tool, terminal, and discovery suites that spawn real processes, so the
provide mapping lives in one place.

The seam itself is still the legacy Cordis system, so the helper keeps depending
on it for +SUBPROCESS-SERVICE-NAME+ and the protocol generics the mounted instance
implements."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.subprocess.subprocess")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
