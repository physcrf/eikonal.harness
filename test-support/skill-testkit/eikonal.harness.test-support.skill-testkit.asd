(defsystem "eikonal.harness.test-support.skill-testkit"
  :description "Mount helper for the native skill registry seam"
  :long-description
  "A suite that used to load the `skill-registry' Cordis plugin mounts the native
SKILL-REGISTRY through the compat adapter instead, provided under
+SKILLS-SERVICE-NAME+.  The helper is shared by the seam's own suite and by
consumer suites whose fixtures used to mount the plugin by name, so the wiring of
the provide mapping lives in one place."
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
