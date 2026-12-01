(defsystem "eikonal.harness.test-support.fs-testkit"
  :description "Mount helper for the native filesystem capability seam"
  :long-description
  "A suite that used to mount a Cordis plugin implementing the filesystem seam
mounts a native provider through the adapter instead, provided under the same
consumer-visible service key.  The helper is shared by the seam's own suite and by
consumer suites whose fixture implements the seam in memory, so the wiring of the
provide mapping lives in one place.

The concrete local backend (FS-LOCAL) is still a legacy Cordis service and is
mounted as before; only providers that are native services go through this
helper.  The native-to-legacy method bridge in NATIVE.FS is what keeps the
generic calls working in either direction."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.fs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
