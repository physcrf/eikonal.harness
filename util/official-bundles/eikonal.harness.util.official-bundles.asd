(defsystem "eikonal.harness.util.official-bundles"
  :description "Common Lisp port of the official bundle catalog"
  :long-description
  "Port of @deepseek-ai/dsh-official-bundles from TypeScript to Common Lisp.

Upstream moved this out of `dsh-app-boot` in 0.2.1-rc.2: the catalog is
installation-owned data that the plugin manager and the boot tree both read, so it
belongs beside them rather than inside one of its consumers.  The port carries the
same two on-demand entries as data; nothing generates them, and a third is a data
edit."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.official-bundles/tests"))))

(defsystem "eikonal.harness.util.official-bundles/tests"
  :description "FiveAM test suite for the official bundle catalog"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.official-bundles"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.official-bundles/tests
                          '#:run-tests)))
