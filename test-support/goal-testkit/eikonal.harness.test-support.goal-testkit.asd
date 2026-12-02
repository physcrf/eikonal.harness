(defsystem "eikonal.harness.test-support.goal-testkit"
  :description "Mount helper for the native goal seam"
  :long-description
  "Mount helper for the native goal service: constructs it from the seam's dependencies, mounts it through the host, and provides +GOAL-SERVICE-NAME+.  Shared by the goal tools, the /goal command, and the goal-round driver suites."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.goal"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
