(defsystem "eikonal.harness.experimental.ptc-runtime-python"
  :description "Common Lisp port of the Python PTC runtime's child-frame validation"
  :long-description
  "Port of @deepseek-ai/dsh-ptc-runtime-python's hostile-input boundary: every frame the child
sends is rebuilt from the members that survive validation, so a forged `truncated', a negative
zero id, or a missing argument cannot change host state.

Not ported (yet): the spawn and bootstrap, the binding dispatch, the child ledger mirror, and the
resource limits.

Components load in the order PACKAGE, PROTOCOL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "protocol"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.ptc-runtime-python/tests"))))

(defsystem "eikonal.harness.experimental.ptc-runtime-python/tests"
  :description "FiveAM test suite for the Python PTC frame validation"
  :depends-on ("eikonal.harness.experimental.ptc-runtime-python" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.ptc-runtime-python/tests '#:run-tests)))
