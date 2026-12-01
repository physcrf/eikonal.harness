(defsystem "eikonal.harness.test-support.skill-testkit"
  :description "Mount helper for the native skill registry seam"
  :long-description
  "A suite that used to load the `skill-registry' Cordis plugin mounts the native
SKILL-REGISTRY through the compat adapter instead, provided under the legacy
consumer-visible +SKILLS-SERVICE-NAME+ key.  The helper is shared by the seam's
own suite and by consumer suites whose fixtures used to mount the legacy plugin
by name, so the wiring of the provide mapping lives in one place.

The record vocabulary and the provider protocol are shared with the legacy
package (NATIVE.SKILL imports and re-exports them), and the native registry
forwards a legacy instance to the legacy implementation, so either spelling of a
consumer call works while the tree row is not yet swapped."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.skill")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
