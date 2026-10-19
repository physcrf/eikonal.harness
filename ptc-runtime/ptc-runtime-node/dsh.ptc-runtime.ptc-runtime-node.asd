(defsystem "dsh.ptc-runtime.ptc-runtime-node"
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
  :depends-on ("uiop" "dsh.util.json" "dsh.util.buffer")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config")
                             (:file "policy")
                             (:file "output")
                             (:file "channel"))))
  :in-order-to ((test-op (test-op "dsh.ptc-runtime.ptc-runtime-node/tests"))))

(defsystem "dsh.ptc-runtime.ptc-runtime-node/tests"
  :description "FiveAM test suite for the Node PTC provider decisions"
  :depends-on ("dsh.ptc-runtime.ptc-runtime-node" "fiveam" "dsh.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "output")
                             (:file "channel"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.ptc-runtime.ptc-runtime-node/tests '#:run-tests)))
