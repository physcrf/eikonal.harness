(defsystem "eikonal.harness.test-support.web-testkit"
  :description "Mount helper for the native web capability seam"
  :long-description
  "A suite that used to mount the ported `web-runtime' plugin mounts the native web
service through the adapter instead, provided under the same consumer-visible
service name.  The helper is shared by the web tools and both provider suites, so
the wiring of the seam's constructor arguments lives in one place."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.web")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
