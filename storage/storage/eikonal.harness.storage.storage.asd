(defsystem "eikonal.harness.storage.storage"
  :description "Common Lisp port of the harness storage hub"
  :long-description
  "Port of @deepseek-ai/dsh-storage from TypeScript to Common Lisp.

The hub a deployment's media are reached through: a named-backend registry plus
mounted data-form facilities.  The hub performs no IO — backends own media, data
forms own semantics — and the domain form is the first form this port mounts.

The backend-facing vocabulary lives here too: the KV facet, its units, and the
unit descriptor every backend projects from its owner's spec.  The original's
interfaces become classes plus generic functions, a descriptor is a plist, the one
regular expression is a predicate, and every promise answers synchronously.  See
each source file header for its own differences.

One upstream file is not ported: `tests/contract.ts', the shared KV conformance
suite the backend specs run.  It exists to be called by a backend's suite, and the
first backend (eikonal.harness.storage.storage-json) is not ported yet, so it lands with that
one rather than sitting unexercised here.  See log.md."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "backend")
                             (:file "registry")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.storage.storage/tests"))))

(defsystem "eikonal.harness.storage.storage/tests"
  :description "FiveAM test suite for the harness storage hub Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.storage.storage" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "registry")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.storage.storage/tests '#:run-tests)))
