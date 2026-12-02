(defsystem "eikonal.harness.test-support.system-prompt-testkit"
  :description "Mount helper for the native system-prompt seam"
  :long-description
  "A suite that used to load the `system-prompt' Cordis plugin mounts the native
SYSTEM-PROMPT through the compat adapter instead, provided under the legacy
consumer-visible +SYSTEM-PROMPT-SERVICE-NAME+ key.  The helper is shared by the
seam's own suite and by consumer suites whose fixtures used to mount the legacy
plugin by name, so the wiring of the service's constructor arguments and its
provide mapping lives in one place.

The key, the shared section names, and the whole refusal family are the legacy
package's (NATIVE.SYSTEM-PROMPT imports and re-exports them), and the native
registry reads the legacy layer aggregate, so either spelling of a consumer call
works while the tree row is not yet swapped."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
