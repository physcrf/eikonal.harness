(defsystem "eikonal.harness.native.credentials-local"
  :description "The file-backed credentials provider as a native service"
  :long-description
  "P3 migration of credentials/credentials-local.  One document under the user's
harness home holds every provider-managed credential, layered against the
launching environment by how much each layer is trusted: the inherited process
environment wins read-only, the managed document loses to it and beats the
invoking directory's `.env', which beats the harness home's `.env'.  Every write
re-reads the document under a cross-process writer lock before patching only its
own entry, and a record mutation runs its caller's decision under that same lock,
so a rotating credential is never lost between processes.

The plugin tail becomes CREDENTIALS-LOCAL-SERVICE, a plain
EIKONAL.HARNESS.NATIVE.SERVICE service: the registration context, the launch
environment, and the row's configuration are constructor arguments, ACTIVATE
validates the configuration, resolves the document path, and reads the document,
and DEACTIVATE marks the provider closed.  The legacy provider was a subclass of
the seam's `credentials' service; this class is not, so the seam's protocol
generic functions are specialized on it directly and a consumer keeps calling the
same operations on the object the tree provides under
EIKONAL.HARNESS.NATIVE.CREDENTIALS:+CREDENTIALS-SERVICE-NAME+.

The watcher and the YAML document remain the boundaries the source system
records: an external edit is folded in when the next write reconciles from disk,
and the document is JSON.

The components load in the order PACKAGE, ERRORS, DOCUMENT, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.credentials"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.atomic-write"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.launch-environment")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "document")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.credentials-local/tests"))))

(defsystem "eikonal.harness.native.credentials-local/tests"
  :description "FiveAM suite for the native file-backed credentials provider"
  :depends-on ("eikonal.harness.native.credentials-local"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.launch-environment"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "local")
                             (:file "records")
                             (:file "migration")
                             (:file "fanout"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.credentials-local/tests '#:run-tests)))
