(defsystem "eikonal.harness.test-support.ptc-runtime-testkit"
  :description "Mount helper for the native PTC execution capability seam"
  :long-description
  "A suite that used to mount a Cordis service implementing the PTC execution seam
mounts a native runtime through the adapter instead, provided under the same
consumer-visible service key.  The helper is shared by the seam's own suite, by
the native PTC tool-executor suite, and by the tool registry's suite, whose fixture
implements the seam in memory, so the wiring of the provide mapping lives in one
place.

The legacy provider the tree row still mounts is untouched; only runtimes that are
native services go through this helper.  The native-to-legacy method bridge in
NATIVE.PTC-RUNTIME is what keeps the generic calls working in either direction."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.ptc-runtime")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
