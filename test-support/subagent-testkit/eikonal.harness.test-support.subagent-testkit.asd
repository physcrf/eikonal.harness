(defsystem "eikonal.harness.test-support.subagent-testkit"
  :description "Mount the native subagent family inside a test tree"
  :long-description
  "Mount helpers for the three native subagent services plus the Host preference service.  A fixture constructs the native instances and mounts them through the host with the provide map that reproduces each consumer-visible key; shared by the continuable, tool, control, and backend suites."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"

               "eikonal.harness.native.subagent"
               "eikonal.harness.native.tool-subagent"
               "eikonal.harness.native.tool-subagent-control")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
