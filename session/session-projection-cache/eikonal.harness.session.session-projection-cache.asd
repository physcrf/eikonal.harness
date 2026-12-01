(defsystem "eikonal.harness.session.session-projection-cache"
  :description "Common Lisp port of the persisted session-projection cache"
  :long-description
  "Port of @deepseek-ai/dsh-session-projection-cache from TypeScript to Common
Lisp.

Durable per-session checkpoints of every projection unit's state, one record per
session on the `session_projcache` storage domain.  The session log stays
authoritative: a checkpoint can lag it but never lead it, a version-mismatched row
is discarded rather than migrated, and every background write is fail-soft, so a
lost write costs a longer tail replay and never a wrong value.  The zero-I/O
listing read and the cold-read fold shortcut are the two ways a consumer avoids
loading a log.

See src/index.lisp for the deviations, chief among them the synchronous write
chain, the interval throttle being evaluated on the next event instead of on a
timer, and the read path canonicalizing a stored record's own members (a
restart's JSON round-trip leaves them string-keyed) before the registry sees them.

The components load in the order PACKAGE, ERRORS, SPEC, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "cosmokit"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.storage.storage-domain"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "spec")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-projection-cache/tests"))))

(defsystem "eikonal.harness.session.session-projection-cache/tests"
  :description "FiveAM test suite for the persisted projection cache port"
  :depends-on ("eikonal.harness.session.session-projection-cache"
               "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.storage.storage"
               "eikonal.harness.native.storage"
               "eikonal.harness.native.compat"
               "eikonal.harness.storage.storage-json"
               "eikonal.harness.storage.storage-domain"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-projection-cache/tests '#:run-tests)))
