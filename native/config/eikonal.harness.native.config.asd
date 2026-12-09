(defsystem "eikonal.harness.native.config"
  :description "The native schema system, typed configuration objects, and the resolved-view macro"
  :long-description
  "I4 of docs/native-architecture.md.  A configuration is a schema object plus a
CLOS instance: each field declares its name, type, default, and whether it is
required; CONFIG-FROM-PLIST validates the whole plist before constructing
anything, so a malformed composition names the field instead of producing a
half-initialized object.

SCHEMA.LISP is the native schema system the tree uses: the constructors, the meta
builders, the callable schema object, SCHEMA-RESOLVE, SCHEMA-PARSE, and the
(VALUES OUTPUT ISSUES) SCHEMA-VALIDATE seam, with the native VALIDATION-ERROR
defined here.  Every consumer depends on this system rather than on a separate
schema framework.

DEFCONFIG-VIEW is also here: the retired EIKONAL.HARNESS.SETTINGS.CONFIG's
resolved-view macro, re-homed so the native settings seam and the native job
registry read a wire object through a generated class, predicate, constructor,
and schema.  The macro builds its generated schema through SCHEMA-OBJECT, so the
view and the schema cannot drift apart.  It keeps a distinct name because
DEFCONFIG above is the typed composition macro; both are definition-surface
macros."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("closer-mop"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "schema")
                             (:file "config")
                             (:file "defconfig")
                             (:file "view")
                             ;; merged from util/chunked-list (RH3.4).
                             (:file "chunked-list-package")
                             (:file "chunked-list-chunked-list"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.config/tests"))))

(defsystem "eikonal.harness.native.config/tests"
  :description "FiveAM suites for the native schema system and typed configuration objects"
  :depends-on ("eikonal.harness.native.config"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "schema"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.config/tests '#:run-tests)))

(defsystem "eikonal.harness.native.config/chunked-list.tests"
  :description "FiveAM suite for the chunked list merged into config"
  :depends-on ("eikonal.harness.native.config"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "chunked-list-package")
                             (:file "chunked-list-suite")
                             (:file "chunked-list-chunked-list"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.chunked-list/tests '#:run-tests)))
