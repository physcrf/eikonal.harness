(defsystem "eikonal.harness.ssh.subprocess-ssh"
  :description "Common Lisp port of the remote subprocess provider's decisions"
  :long-description
  "Port of @deepseek-ai/dsh-subprocess-ssh's provider-independent half: the environment a remote
spawn carries (with its explicit unset tombstone), and the exit facts a remote outcome states.

Not ported (yet): the streams, the prepared-process handshake, the terminal handles, and the
quiescence dance.

Components load in the order PACKAGE, REMOTE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "remote"))))
  :in-order-to ((test-op (test-op "eikonal.harness.ssh.subprocess-ssh/tests"))))

(defsystem "eikonal.harness.ssh.subprocess-ssh/tests"
  :description "FiveAM test suite for the remote subprocess decisions"
  :depends-on ("eikonal.harness.ssh.subprocess-ssh" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.ssh.subprocess-ssh/tests '#:run-tests)))
