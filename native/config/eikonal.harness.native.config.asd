(defsystem "eikonal.harness.native.config"
  :description "The native schema system, typed configuration objects, and the resolved-view macro"
  :long-description
  "I4 of docs/native-architecture.md.  A configuration is a schema object plus a
CLOS instance: each field declares its name, type, default, and whether it is
required; CONFIG-FROM-PLIST validates the whole plist before constructing
anything, so a malformed composition names the field instead of producing a
half-initialized object.

SCHEMA.LISP is the native replacement for the Schemastery surface the tree uses:
the constructors, the meta builders, the callable schema object, SCHEMA-RESOLVE,
SCHEMA-PARSE, and the (VALUES OUTPUT ISSUES) SCHEMA-VALIDATE seam, with the
native VALIDATION-ERROR defined here.  The rest of this system depends on it
rather than on the framework it replaces.

DEFCONFIG-VIEW is also here: the retired EIKONAL.HARNESS.SETTINGS.CONFIG's
resolved-view macro, re-homed so the native settings seam and the native job
registry read a wire object through a generated class, predicate, constructor,
and schema.  That macro still builds its generated schema through SCHEMASTERY
because the systems it already serves (SETTINGS, AGENT-LOOP, JOBS-LOCAL, and
TERMINAL-BASH) have not migrated yet; the migration report states what replacing
that generator will take.  It keeps a distinct name because DEFCONFIG above is
the typed composition macro; both are definition-surface macros and neither
bridges to the retired package."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("schemastery"
               "closer-mop"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "schema")
                             (:file "config")
                             (:file "defconfig")
                             (:file "view"))))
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
