(defsystem "eikonal.harness.test-support.compaction-testkit"
  :description "Mount helper for the native compaction capability seam"
  :long-description
  "A suite that used to mount a Cordis service implementing the compaction seam
mounts a native engine through the adapter instead, provided under the same
consumer-visible service key.  The helper is shared by the seam's own suite and by
consumer suites whose fixture implements the seam in memory, so the wiring of the
provide mapping lives in one place.

The legacy provider (BASIC-COMPACTION-ENGINE) is still a Cordis service and is
mounted as before; only engines that are native services go through this helper.
The native-to-legacy method bridge in NATIVE.COMPACTION is what keeps the generic
calls working in either direction."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.compaction")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
