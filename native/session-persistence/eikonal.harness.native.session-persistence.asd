(defsystem "eikonal.harness.native.session-persistence"
  :description "The durable session-persistence seam as a native service"
  :long-description
  "P3 migration of session/session-persistence.  The Service Definition of the
durable session-storage seam and everything every backend shares: the error
vocabulary, the per-session handle contract, the backend-shared storage
validation, and the format refusals.  A backend stores events as an append-only
log and carries non-replayable header metadata separately; callers address one
stored session through a handle obtained from CREATE or OPEN.

Every name the seam owns is authored here: +SESSION-PERSISTENCE-SERVICE-NAME+, the
SESSION-PERSISTENCE service class, the eleven conditions, the five protocol
generics and their unimplemented defaults, the storage contract, and the revision
token.  The retired EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE package is no
longer a dependency, so there is one spelling of the key, the generics, and the
conditions.  The JSONL backend imports these names and specializes the generics
directly; it does not subclass the seam.

There is no asynchrony: every operation that answered a promise answers its
value, which is the same reading EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS and
EIKONAL.HARNESS.CORE.SESSION's store already take."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.util.values"
               "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "revision")
                             (:file "handle")
                             (:file "storage-contract")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.session-persistence/tests"))))

(defsystem "eikonal.harness.native.session-persistence/tests"
  :description "FiveAM test suite for the native session-persistence seam"
  :depends-on ("eikonal.harness.native.session-persistence"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "storage-contract"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.session-persistence/tests '#:run-tests)))
