(defsystem "eikonal.harness.test-support.session-projection-testkit"
  :description "Mount helper for the native session-projection registry"
  :long-description
  "K1 test support: a suite that used to mount the ported registry plugin mounts the
native registry through the adapter instead, provided under the same consumer name."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
