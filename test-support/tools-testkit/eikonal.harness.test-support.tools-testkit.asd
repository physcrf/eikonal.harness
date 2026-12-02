(defsystem "eikonal.harness.test-support.tools-testkit"
  :description "Mount helper for the native tool registry"
  :long-description
  "Mount helper for the native tool registry: mounts TOOL-RUNTIME-SERVICE through the host and provides +TOOL-RUNTIME-SERVICE-NAME+.  The registry takes its prompt registry and four optional capability seams as constructor arguments; the helper wires the ones a fixture supplies and leaves the rest at their documented degrade."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
