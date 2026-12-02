(defsystem "eikonal.harness.test-support.subagent-testkit"
  :description "Mount the native subagent family inside a test tree"
  :long-description
  "The subagent family is three native services plus one Host preference service.
A fixture that used to mount the Cordis plugins by name now constructs the native
instances and mounts them through NATIVE-CONTEXT-PLUGIN with the provide map that
reproduces each consumer-visible key.  The helpers here are shared because the
continuable, tool, control, and backend suites all need the same mount shape."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.subagent"
               "eikonal.harness.native.tool-subagent"
               "eikonal.harness.native.tool-subagent-control")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
