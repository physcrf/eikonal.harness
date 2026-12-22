(defsystem "eikonal.harness.native.credentials"
  :description "The credential-reference seam as a native service"
  :long-description
  "Port of credentials/credentials,   The two key grammars, the resolved-value and record shapes, the
configuration-surface views, the failure classes, and the committed-change
fan-out are unchanged; the abstract service becomes CREDENTIALS, a plain
DEFINE-SERVICE class that does not inherit a framework service base: the composition provides
the instance under +CREDENTIALS-SERVICE-NAME+, and a framework service would be
activated a second time by that provide.  The registration context is a
constructor argument, so the fan-out keeps dispatching through the host's event bus with no a context lookup; ACTIVATE resets the disposer list and
DEACTIVATE runs it in reverse.

Every name in the seam is authored here: the service-name key, the two grammars,
the record vocabulary, the eleven operations, CREDENTIALS-ERROR,
UNIMPLEMENTED-OPERATION-ERROR, and the two notification functions.  The retired
EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS package is no longer a dependency, so
there is one spelling of the key a consumer resolves and the operations every
provider implements.

The components load in the order PACKAGE, ERRORS, TYPES, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "cl-ppcre"
               "eikonal.harness.native.service"
               ;; merged from native/anonymous-user-id (RH3.4): the id file uses
               ;; the workspace path helper and the uuid generator.
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.crypto"
               ;; merged from native/credentials-local (RH3.4): the local
               ;; document provider is this seam's backend.
               "eikonal.harness.util.launch-environment")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "index")
                             ;; merged from native/anonymous-user-id (RH3.4): the
                             ;; package first, then the implementation.
                             (:file "anonymous-user-id-package")
                             (:file "anonymous-user-id")
                             ;; merged from native/credentials-local.
                             (:file "credentials-local-package")
                             (:file "credentials-local-errors")
                             (:file "credentials-local-document")
                             (:file "credentials-local-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.credentials/tests"))))

(defsystem "eikonal.harness.native.credentials/tests"
  :description "FiveAM test suite for the native credential-reference seam"
  :depends-on ("eikonal.harness.native.credentials"

               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "memory")
                             (:file "credentials"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.credentials/tests '#:run-tests)))

(defsystem "eikonal.harness.native.credentials/anonymous-user-id.tests"
  :description "FiveAM suite for the anonymous-user-id face merged into credentials"
  :depends-on ("eikonal.harness.native.credentials"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "anonymous-user-id-package")
                             (:file "anonymous-user-id-suite")
                             (:file "anonymous-user-id-index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.anonymous-user-id/tests '#:run-tests)))

(defsystem "eikonal.harness.native.credentials/local.tests"
  :description "FiveAM suite for the local credential document provider merged into credentials"
  :depends-on ("eikonal.harness.native.credentials"
               "eikonal.harness.native.host"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "credentials-local-package")
                             (:file "credentials-local-suite")
                             (:file "credentials-local-local")
                             (:file "credentials-local-records")
                             (:file "credentials-local-migration")
                             (:file "credentials-local-fanout"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.credentials-local/tests
                          '#:run-tests)))
