(defsystem "eikonal.harness.ptc-runtime.ptc-runtime-node"
  :description "Common Lisp port of the Node PTC provider's bounds and policy invalidation"
  :long-description
  "Port of @deepseek-ai/dsh-ptc-runtime-node's provider-independent half: the configuration
bounds with their defaults and validation, and the process invalidation a session file-policy
change triggers.

Not ported (yet): the launch carriers, the persistent REPL, the channel framing, and the
output ledger.

Components load in the order PACKAGE, CONFIG, POLICY, OUTPUT, CHANNEL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.json" "eikonal.harness.util.buffer")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config")
                             (:file "policy")
                             (:file "output")
                             (:file "channel"))))
  :in-order-to ((test-op (test-op "eikonal.harness.ptc-runtime.ptc-runtime-node/tests"))))

(defsystem "eikonal.harness.ptc-runtime.ptc-runtime-node/tests"
  :description "FiveAM test suite for the Node PTC provider decisions"
  :depends-on ("eikonal.harness.ptc-runtime.ptc-runtime-node" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "output")
                             (:file "channel"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.ptc-runtime.ptc-runtime-node/tests '#:run-tests)))
