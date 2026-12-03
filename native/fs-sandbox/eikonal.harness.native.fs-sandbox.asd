(defsystem "eikonal.harness.native.fs-sandbox"
  :description "The sandbox-enforcing filesystem backend as a native service"
  :long-description
  "Port of fs/fs-sandbox.  The per-call policy fence, the containment
predicate, and the structured FS_SANDBOX_DENIED are unchanged; the upstream
DEFSERVICE subclass of the local backend becomes SANDBOXED-FILE-SYSTEM, a plain
EIKONAL.HARNESS.NATIVE.SERVICE service.  The native class decorates a base
filesystem instead of inheriting the local implementation: every read, metadata
query, listing, and resolution is forwarded to the base backend, and only the
three mutations are intercepted by the fence.  The base backend, the sandbox
policy instance, and the row's configuration are constructor arguments, so no
body resolves a service through a context lookup.

The service implements the EIKONAL.HARNESS.NATIVE.FS protocol directly, so a
native consumer calls the same generics it calls on any provider; the seam owns
the condition, the closed code set, and the key the tree provides it under.

The components load in the order PACKAGE, CONTAINMENT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.util.workspace-path")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "containment")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.fs-sandbox/tests"))))

(defsystem "eikonal.harness.native.fs-sandbox/tests"
  :description "FiveAM suite for the native sandbox-enforcing filesystem backend"
  :depends-on ("eikonal.harness.native.fs-sandbox"
               "eikonal.harness.native.fs"

               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-sandbox/tests '#:run-tests)))
