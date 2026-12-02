(defsystem "eikonal.harness.native.ssh-helper-runtime"
  :description "Native port of the SSH helper runtime's dispatch decision"
  :long-description
  "P3 migration of ssh/ssh-helper-runtime.  The package is renamed to
eikonal.harness.native.ssh-helper-runtime and the legacy system is retired; the decision surface and
its checks are unchanged.  The ported sources had no plugin tail, so no
service class or context lookup is introduced.

Port of @deepseek-ai/dsh-ssh-helper-runtime's entry selection.

INDEX.LISP answers which co-shipped entry one bootstrap runs — the PTC process, a
selected subprocess runner, or the SSH helper — and which environment variables the
dispatch consumes.

Not ported: the Node SEA loader, the Landlock native module resolution, and the entries
themselves; the port's image does not run as a single-executable application.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.ssh-helper-runtime/tests"))))

(defsystem "eikonal.harness.native.ssh-helper-runtime/tests"
  :description "FiveAM test suite for the SSH helper runtime port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.ssh-helper-runtime" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.ssh-helper-runtime/tests '#:run-tests)))
