(defsystem "eikonal.harness.test-support.settings-testkit"
  :description "Mount helper for the native user-settings seam"
  :long-description
  "A suite that used to mount a settings provider as a Cordis plugin mounts the
native settings service through the adapter instead, provided under the legacy
service key every consumer already resolves.  The helper also carries the
in-memory provider the migrated consumer suites share, so the wiring of the
service's constructor arguments and its provide mapping lives in one place."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.settings")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
