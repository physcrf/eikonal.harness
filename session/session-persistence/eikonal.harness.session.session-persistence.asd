(defsystem "eikonal.harness.session.session-persistence"
  :description "Common Lisp port of the harness durable session persistence seam"
  :long-description
  "Port of @deepseek-ai/dsh-session-persistence from TypeScript to Common Lisp.

The Service Definition of the durable session-storage seam and everything every
backend shares: the error vocabulary, the per-session handle contract, the
backend-shared storage validation, and the format refusals.  A backend stores
events as an append-only log and carries non-replayable header metadata
separately; callers address one stored session through a handle obtained from
CREATE or OPEN.

Three peer dependencies of the original are not dependencies here.  `dsh-brand'
brands two identities whose constructors are identity casts, and is recorded as
not ported; `dsh-timeout' is only the type of the `signal' a backend observes,
and this system carries the option without reading it; `dsh-scope' appears in the
original's dev dependencies for its test harness, which is not ported here.

There is no asynchrony: every operation that answered a promise answers its
value, which is the same reading EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS and
EIKONAL.HARNESS.CORE.SESSION's store already take."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.util.values"
               "eikonal.harness.core.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "revision")
                             (:file "handle")
                             (:file "storage-contract")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-persistence/tests"))))

(defsystem "eikonal.harness.session.session-persistence/tests"
  :description "FiveAM test suite for the session-persistence seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-persistence"
               "eikonal.harness.core.session"
               "eikonal.harness.util.json"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "storage-contract"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-persistence/tests '#:run-tests)))
