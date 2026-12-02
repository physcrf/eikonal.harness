(defsystem "eikonal.harness.test-support.shell-testkit"
  :description "Mount helper for the native bash execution capability seam"
  :long-description
  "A suite that used to mount a Cordis service implementing the bash execution
seam mounts a native executor through the adapter instead, provided under the same
consumer-visible service key.  The helper is shared by the seam's own suite and by
consumer suites whose fixture implements the seam in memory, so the wiring of the
provide mapping lives in one place.

The concrete providers (BASH-LOCAL, BASH-SANDBOX) are native services and mount
through this same helper; the one-way adapter mapping is all that is left of the
old bridge."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.shell")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
