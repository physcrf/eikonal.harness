(defsystem "eikonal.harness.boot.hmr"
  :description "Common Lisp port of the HMR exclusive-transaction contract"
  :long-description
  "Port of `Hmr.runExclusive' from @deepseek-ai/dsh-hmr: a transaction that cannot nest,
that refuses to start once the hub is disposed, and whose failure does not poison the
next attempt.

Not ported: the watcher, the module graph, the package manifests, and the reload pipeline.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.hmr/tests"))))

(defsystem "eikonal.harness.boot.hmr/tests"
  :description "FiveAM test suite for the HMR exclusive transaction"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.boot.hmr" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.hmr/tests '#:run-tests)))
