(defsystem "eikonal.harness.native.fs-ssh"
  :description "Native port of the remote filesystem and sandbox decisions"
  :long-description
  "P3 migration of ssh/fs-ssh.  The package is renamed to
eikonal.harness.native.fs-ssh and the legacy system is retired; the decision surface and
its checks are unchanged.  The ported sources had no plugin tail, so no
service class or context lookup is introduced.

Port of @deepseek-ai/dsh-fs-ssh and @deepseek-ai/dsh-sandbox-ssh's provider-independent half: the
POSIX containment rule, the filesystem error vocabulary, and the confinement facts a remote sandbox
answers.

Not ported (yet): the provider classes, the RPC calls, and the text stream iteration.

Components load in the order PACKAGE, REMOTE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "remote"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.fs-ssh/tests"))))

(defsystem "eikonal.harness.native.fs-ssh/tests"
  :description "FiveAM test suite for the remote filesystem and sandbox decisions"
  :depends-on ("eikonal.harness.native.fs-ssh" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-ssh/tests '#:run-tests)))
