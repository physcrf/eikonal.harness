(defsystem "eikonal.harness.test-support.agent-testkit"
  :description "Mount helper for the native agent registry"
  :long-description
  "A suite that used to mount the `agent-registry' Cordis plugin by name mounts the
native AGENT-REGISTRY through the compat adapter instead, provided under the
legacy consumer-visible +AGENTS-SERVICE-NAME+ key.  The helper resolves the
session-projection registry the service takes as a constructor argument and wires
the `internal/status' listener capability, so that construction lives in one place
for the seam's own suite and for every consumer fixture.

The key, the live-agent classes, the value structures, and the whole refusal
family are the legacy package's (NATIVE.AGENT imports and re-exports them), and
the native registry reads and writes the legacy aggregate, so either spelling of a
consumer call works while the tree row is not yet swapped."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
