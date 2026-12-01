(defsystem "eikonal.harness.test-support.goal-testkit"
  :description "Mount helper for the native goal seam"
  :long-description
  "A suite that used to mount the goal service as a Cordis plugin mounts the
native service through the adapter instead, provided under the legacy
consumer-visible key.  The helper is shared by the seam's own suite and by the
consumer suites (the goal tools, the /goal command, the goal-round driver) so the
wiring of the service's constructor arguments and `:provide' mapping lives in one
place.  Consumer suites still import the legacy key through the native package's
re-export, and the native service's bidirectional bridge is what keeps the seam
working while the tree row is not yet swapped."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.goal"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
