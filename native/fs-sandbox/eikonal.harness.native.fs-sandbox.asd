(defsystem "eikonal.harness.native.fs-sandbox"
  :description "The sandbox-enforcing filesystem backend as a native service"
  :long-description
  "P3 migration of fs/fs-sandbox.  The per-call policy fence, the containment
predicate, and the structured FS_SANDBOX_DENIED are unchanged; the Cordis
DEFSERVICE subclass of the local backend becomes SANDBOXED-FILE-SYSTEM, a plain
EIKONAL.HARNESS.NATIVE.SERVICE service.  The native class decorates a base
filesystem instead of inheriting the local implementation: every read, metadata
query, listing, and resolution is forwarded to the base backend, and only the
three mutations are intercepted by the fence.  The base backend, the sandbox
policy instance, and the row's configuration are constructor arguments, so no
body resolves a service through `cordis:context-get'.

The service implements the EIKONAL.HARNESS.NATIVE.FS protocol directly, so a
native consumer calls the same generics it calls on any provider.  The legacy
spelling of each generic is specialized on the native class at the end of
INDEX.LISP as well, because the tree row is not swapped yet: a legacy consumer
that resolves the provided `fs' service still reaches the same method.

The components load in the order PACKAGE, CONTAINMENT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "eikonal.harness.native.fs"
               "eikonal.harness.fs.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.native.sandbox-policy")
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
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-sandbox/tests '#:run-tests)))
