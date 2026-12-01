(defsystem "eikonal.harness.native.fs"
  :description "The filesystem capability seam as a native service"
  :long-description
  "P3 migration of fs/fs.  The target and metadata vocabulary, the observation
owner seam, the typed error and its closed code set, and every provider primitive
are unchanged; the Cordis service tail becomes FILE-SYSTEM, a plain
DEFINE-SERVICE class that is not a `cordis:service'.  The seam has no service
dependencies of its own, so the constructor takes only the native service's own
name and the class keeps the disposer list its ACTIVATE resets and its DEACTIVATE
runs in reverse.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +FS-SERVICE-NAME+, FS-ERROR, and the thirteen code constants are
imported and re-exported, so the key a consumer resolves and the condition a
legacy provider signals are the same objects under both spellings.  The sixteen
protocol generics are specialized in both directions at the end of SERVICE.LISP:
a legacy provider (FS-LOCAL, FS-SANDBOX) dispatches a native consumer through the
legacy generic, and a native provider dispatches a legacy consumer through the
native generic.  The bridge goes away with the legacy package.

The components load in the order PACKAGE, ERRORS, TYPES, SERVICE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.fs.fs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.fs/tests"))))

(defsystem "eikonal.harness.native.fs/tests"
  :description "FiveAM test suite for the native filesystem seam"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs/tests '#:run-tests)))
