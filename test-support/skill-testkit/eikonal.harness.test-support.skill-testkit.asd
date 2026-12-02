(defsystem "eikonal.harness.test-support.skill-testkit"
  :description "Mount helper for the native skill registry seam"
  :long-description
  "Mount helper for the native skill registry: mounts SKILL-REGISTRY through the host and provides +SKILLS-SERVICE-NAME+.  Shared by the seam's own suite and by consumer fixtures."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.skill")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
