(defsystem "eikonal.harness.test-support.sandbox-policy-testkit"
  :description "Mount helper for the native sandbox policy service"
  :long-description
  "K1 test support: a suite that used to mount the ported `sandbox-policy' plugin
mounts the native service through the compat adapter instead, provided under the
same consumer-visible key.  The helper discovers the projection registry (the
mandatory injection) and the prompt registry (the optional one) already mounted in
the surrounding tree, constructs the native service from those instances, and
answers the instance and its mounting fiber."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
