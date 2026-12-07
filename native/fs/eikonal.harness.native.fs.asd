(defsystem "eikonal.harness.native.fs"
  :description "The filesystem capability seam as a native service"
  :long-description
  "Port of fs/fs.  The target and metadata vocabulary, the observation
owner seam, the typed error and its closed code set, and every provider primitive
are unchanged; the upstream service tail becomes FILE-SYSTEM, a plain
DEFINE-SERVICE class that is not a framework service.  The seam has no service
dependencies of its own, so the constructor takes only the native service's own
name and the class keeps the disposer list its ACTIVATE resets and its DEACTIVATE
runs in reverse.

Every name in the seam is authored here: +FS-SERVICE-NAME+, FS-ERROR and its
closed code set, the vocabulary readers, the observation-owner generic,
MAKE-FS-ERROR, the refusals in ERRORS.LISP, and the sixteen protocol generics in
SERVICE.LISP.  The retired EIKONAL.HARNESS.FS.FS package is no longer a
dependency, so there is one spelling of the condition, the codes, and the key a
consumer resolves.  Every backend imports these names rather than re-authoring
them.

The components load in the order PACKAGE, ERRORS, TYPES, SERVICE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.workspace-path"
               "uiop"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "fs-package")
                             (:file "fs-errors")
                             (:file "fs-types")
                             (:file "fs-service")
                             (:file "fs-local-package")
                             (:file "fs-local-errors")
                             (:file "fs-local-fsio")
                             (:file "fs-local-index")
                             (:file "fs-observation-package")
                             (:file "fs-observation-gate")
                             (:file "fs-observation-service")
                             (:file "fs-sandbox-package")
                             (:file "fs-sandbox-containment")
                             (:file "fs-sandbox-index")
                             (:file "fs-patch-package")
                             (:file "fs-patch-parse")
                             (:file "fs-patch-apply"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.fs/tests"))))

(defsystem "eikonal.harness.native.fs/tests"
  :description "FiveAM test suite for the native filesystem seam"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.test-support"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs/tests '#:run-tests)))
