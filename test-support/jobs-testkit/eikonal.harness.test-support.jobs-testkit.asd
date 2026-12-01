(defsystem "eikonal.harness.test-support.jobs-testkit"
  :description "Mount helper for the native job-registry seam"
  :long-description
  "A suite that used to mount the job-registry seam as a Cordis plugin mounts the
native registry through the adapter instead, provided under the legacy
consumer-visible service key.  The helper is shared by the seam's own suite so the
wiring of the registry's `:provide' mapping lives in one place; consumer suites
still mount the legacy LOCAL-JOB-REGISTRY provider, and the native seam's
bidirectional generic bridge is what keeps those calls working while the tree row
is not yet swapped."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.jobs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
