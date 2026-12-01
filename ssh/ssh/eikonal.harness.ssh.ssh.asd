(defsystem "eikonal.harness.ssh.ssh"
  :description "Common Lisp port of the SSH helper protocol's wire validation"
  :long-description
  "Port of @deepseek-ai/dsh-ssh's schema half: the remote path rule, the spawn request with its
stdio-or-terminal choice, the handshake, stream endpoints, exit facts, output snapshots, and the
snapshot frame limit.

Not ported (yet): the connection service, the helper RPC peer, the remote processes and text
streams, and the provider.

Components load in the order PACKAGE, SCHEMAS, STREAM-SECURITY."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "schemas")
                             (:file "stream-security"))))
  :in-order-to ((test-op (test-op "eikonal.harness.ssh.ssh/tests"))))

(defsystem "eikonal.harness.ssh.ssh/tests"
  :description "FiveAM test suite for the SSH wire validation"
  :depends-on ("eikonal.harness.ssh.ssh" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "stream-security"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.ssh.ssh/tests '#:run-tests)))
