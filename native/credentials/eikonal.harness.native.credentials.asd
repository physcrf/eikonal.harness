(defsystem "eikonal.harness.native.credentials"
  :description "The credential-reference seam as a native service"
  :long-description
  "P3 migration of credentials/credentials, and the retirement of the legacy
package.  The two key grammars, the resolved-value and record shapes, the
configuration-surface views, the failure classes, and the committed-change
fan-out are unchanged; the abstract Cordis service becomes CREDENTIALS, a plain
DEFINE-SERVICE class that does NOT inherit `cordis:service': the adapter provides
the instance under +CREDENTIALS-SERVICE-NAME+, and a framework service would be
activated a second time by that provide.  The registration context is a
constructor argument, so the fan-out keeps dispatching through the host's Cordis
event bus with no `cordis:context-get'; ACTIVATE resets the disposer list and
DEACTIVATE runs it in reverse.

Every name in the seam is authored here: the service-name key, the two grammars,
the record vocabulary, the eleven operations, CREDENTIALS-ERROR,
UNIMPLEMENTED-OPERATION-ERROR, and the two notification functions.  The retired
EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS package is no longer a dependency, so
there is one spelling of the key a consumer resolves and the operations every
provider implements.

The components load in the order PACKAGE, ERRORS, TYPES, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "eikonal.harness.native.service")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.credentials/tests"))))

(defsystem "eikonal.harness.native.credentials/tests"
  :description "FiveAM test suite for the native credential-reference seam"
  :depends-on ("eikonal.harness.native.credentials"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "cordis"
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
