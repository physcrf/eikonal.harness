(defsystem "eikonal.harness.native.config"
  :description "Typed configuration objects and the DEFCONFIG macro"
  :long-description
  "I4 of docs/native-architecture.md.  A configuration is a schema object plus a
CLOS instance: each field declares its name, type, default, and whether it is
required; CONFIG-FROM-PLIST validates the whole plist before constructing
anything, so a malformed composition names the field instead of producing a
half-initialized object.

This is not a general schema library.  It is the subset the harness's own
configuration needs, spelled so a service can depend on it without dragging in
the framework it replaces."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "defconfig"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.config/tests"))))

(defsystem "eikonal.harness.native.config/tests"
  :description "FiveAM suite for typed configuration objects"
  :depends-on ("eikonal.harness.native.config"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.config/tests '#:run-tests)))
