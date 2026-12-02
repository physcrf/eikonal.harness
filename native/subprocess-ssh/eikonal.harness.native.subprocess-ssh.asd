(defsystem "eikonal.harness.native.subprocess-ssh"
  :description "Native port of the remote subprocess provider's decisions"
  :long-description
  "P3 migration of ssh/subprocess-ssh.  The package is renamed to
eikonal.harness.native.subprocess-ssh and the legacy system is retired; the decision surface and
its checks are unchanged.  The ported sources had no plugin tail, so no
service class or context lookup is introduced.

Port of @deepseek-ai/dsh-subprocess-ssh's provider-independent half: the environment a remote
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.subprocess-ssh/tests"))))

(defsystem "eikonal.harness.native.subprocess-ssh/tests"
  :description "FiveAM test suite for the remote subprocess decisions"
  :depends-on ("eikonal.harness.native.subprocess-ssh" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.subprocess-ssh/tests '#:run-tests)))
