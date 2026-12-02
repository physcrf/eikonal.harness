(defsystem "eikonal.harness.test-support.agent-testkit"
  :description "Mount helper for the native agent registry"
  :long-description
  "Mount helper for the native agent registry.  A suite constructs AGENT-REGISTRY through the host, resolving the session-projection registry it takes as a constructor argument and wiring the `internal/status' listener capability, so construction lives in one place for the seam's own suite and every consumer fixture.  The key, the live-agent classes, the value structures, and the refusal family live in NATIVE.AGENT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
