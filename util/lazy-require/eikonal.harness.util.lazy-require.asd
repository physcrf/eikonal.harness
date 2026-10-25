(defsystem "eikonal.harness.util.lazy-require"
  :description "Common Lisp port of the harness caller-relative lazy loader"
  :long-description
  "Port of @deepseek-ai/dsh-lazy-require from TypeScript to Common Lisp.

The original builds a success-cached, zero-argument loader around Node's
caller-relative `require`, so a package can declare a CommonJS-compatible Host
dependency and pay for resolving it only on first use, with a failed load left
uncached so a corrected installation can be retried.

There is no runtime module resolution here: a dependency a caller would have
resolved through `require` is already loaded when the loader is built, so
CREATE-LAZY-REQUIRE answers the value it is handed and the cache/retry semantics
it exists for have no counterpart.  See src/index.lisp for the full reading."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.lazy-require/tests"))))

(defsystem "eikonal.harness.util.lazy-require/tests"
  :description "FiveAM test suite for the harness lazy loader Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.lazy-require" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.lazy-require/tests '#:run-tests)))
