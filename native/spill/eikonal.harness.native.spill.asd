(defsystem "eikonal.harness.native.spill"
  :description "The spill storage seam as a native service"
  :long-description
  "P3 migration of spill/spill.  The locator and the four plain data shapes, the
vocabulary readers, the SAVE-TEXT generic, and the two conditions are unchanged;
the Cordis abstract service becomes SPILL-STORE, a plain DEFINE-SERVICE class
that is not a `cordis:service'.  The seam has no service dependencies of its own,
so the constructor takes only the native service's own name, and the class keeps
the disposer list its ACTIVATE resets and its DEACTIVATE runs in reverse.

Every name in the seam is authored here: +SPILL-STORE-SERVICE-NAME+, SPILL-ERROR
and its code, UNIMPLEMENTED-SAVE-TEXT-ERROR, the vocabulary readers, and
SAVE-TEXT.  The retired EIKONAL.HARNESS.SPILL.SPILL package is no longer a
dependency, so there is one spelling of the condition, the accessors, and the key
a consumer resolves.  Every backend implements SAVE-TEXT directly rather than
subclassing a framework service.

The components load in the order PACKAGE, ERRORS, SPILL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "spill"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.spill/tests"))))

(defsystem "eikonal.harness.native.spill/tests"
  :description "FiveAM test suite for the native spill seam"
  :depends-on ("eikonal.harness.native.spill"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "spill"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.spill/tests '#:run-tests)))
