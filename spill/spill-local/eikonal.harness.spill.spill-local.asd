(defsystem "eikonal.harness.spill.spill-local"
  :description "Common Lisp port of the harness local spill backend"
  :long-description
  "Port of @deepseek-ai/dsh-spill-local from TypeScript to Common Lisp.

LOCAL-SPILL-STORE is the spill backend that writes to a local filesystem: an
exclusive owner-only file below a private, session-scoped directory, answered as
a path locator with read and grep guidance.  After activation it runs one
best-effort sweep reclaiming spill files older than the configured age.

STORE.LISP and CLEANUP.LISP know nothing about cordis and are exercised directly;
INDEX.LISP is the service that wires them to the framework.  Four differences
from the original are recorded in the source file headers: paths are joined by
hand, the session digest is MD5 rather than SHA-256, randomness comes from
EIKONAL.HARNESS.UTIL.CRYPTO:RANDOM-OCTETS, and every time is Unix epoch seconds rather than
milliseconds.  The startup sweep is synchronous, because there is no promise to
launch it without awaiting; see INDEX.LISP."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "eikonal.harness.spill.spill" "eikonal.harness.util.crypto" "eikonal.harness.fs.fs-local"
               "schemastery")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "store")
                             (:file "cleanup")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.spill.spill-local/tests"))))

(defsystem "eikonal.harness.spill.spill-local/tests"
  :description "FiveAM test suite for the harness local spill backend Common Lisp port"
  :depends-on ("eikonal.harness.spill.spill-local" "eikonal.harness.fs.fs-local" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "store")
                             (:file "cleanup")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.spill.spill-local/tests '#:run-tests)))
