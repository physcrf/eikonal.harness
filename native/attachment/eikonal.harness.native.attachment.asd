(defsystem "eikonal.harness.native.attachment"
  :description "The durable attachment storage seam as a native service"
  :long-description
  "Port of attachment/attachment,   The durable and wire vocabulary, the two closed error-code sets, the
pure request-image geometry, and the wire-form base64 admission are unchanged;
the abstract service becomes ATTACHMENT-STORE, a plain DEFINE-SERVICE class
that does not inherit a framework service base: the composition provides the instance under
+ATTACHMENTS-SERVICE-NAME+, and a framework service would be activated a second
time by that provide.  ACTIVATE resets the disposer list and DEACTIVATE runs it in
reverse; the abstract seam owns no registration of its own, so the list is
normally empty.  A provider implements the generic functions directly instead of
inheriting this class, which is the same shape the sibling bash executor seam
takes.

Every name in the seam is authored here: the service-name constant, the durable
and wire readers, the projected geometry, ATTACHMENT-ERROR and its code sets,
UNIMPLEMENTED-OPERATION-ERROR, and the protocol generics.  The retired
EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT package is no longer a dependency, so there
is one spelling of the key a consumer resolves, the condition a provider signals,
and the operations every provider implements.

The components load in the order PACKAGE, ERRORS, TYPES, REQUEST-PROJECTION,
INDEX, ADMISSION.  ERRORS holds the one failure class and the two closed code
sets; TYPES the durable and wire vocabulary; REQUEST-PROJECTION the pure
request-image geometry; INDEX the service, its generics, and every concrete
member; ADMISSION the wire-form base64 admission, which needs the service's
generic functions and so loads last.  The two members that delegate to
ADMISSION — ATTACHMENT-STORE-ADMIT-PROMPT-CONTENT and
ATTACHMENT-STORE-ADMIT-ENCODED-FILE — are defined with it, in the file whose
functions they call."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cosmokit"
               "eikonal.harness.native.service"
               "eikonal.harness.util.timeout"
               ;; merged from native/attachment-local (RH3.4): the local store
               ;; is this seam's backend.
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "request-projection")
                             (:file "index")
                             (:file "admission")
                             ;; merged from native/attachment-local.
                             (:file "attachment-local-package")
                             (:file "attachment-local-errors")
                             (:file "attachment-local-sha256")
                             (:file "attachment-local-ladder")
                             (:file "attachment-local-image")
                             (:file "attachment-local-encoder")
                             (:file "attachment-local-normalization")
                             (:file "attachment-local-request-image")
                             (:file "attachment-local-store")
                             (:file "attachment-local-file-store")
                             (:file "attachment-local-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.attachment/tests"))))

(defsystem "eikonal.harness.native.attachment/tests"
  :description "FiveAM test suite for the native durable attachment storage seam"
  :depends-on ("eikonal.harness.native.attachment"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "request-projection")
                             (:file "admission")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.attachment/tests '#:run-tests)))

(defsystem "eikonal.harness.native.attachment/local.tests"
  :description "FiveAM suite for the local attachment store merged into attachment"
  :depends-on ("eikonal.harness.native.attachment"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "attachment-local-package")
                             (:file "attachment-local-suite")
                             (:file "attachment-local-sha256")
                             (:file "attachment-local-ladder")
                             (:file "attachment-local-store")
                             (:file "attachment-local-image")
                             (:file "attachment-local-file-store")
                             (:file "attachment-local-service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.attachment-local/tests
                          '#:run-tests)))
