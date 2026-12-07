(defsystem "eikonal.harness.test-support.compaction-testkit"
  :description "Mount helper for the native compaction capability seam"
  :long-description
  "Mount helper for the native compaction seam.  A suite mounts a native engine through the host and provides it under the consumer-visible service key; the helper is shared by the seam's own suite and by consumer suites whose fixture implements the seam in memory, so the provide mapping lives in one place."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.compaction-basic")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
