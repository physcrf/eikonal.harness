(defsystem "eikonal.harness.attachment.attachment"
  :description "Common Lisp port of the harness durable attachment storage seam"
  :long-description
  "Port of @deepseek-ai/dsh-attachment from TypeScript to Common Lisp.

ATTACHMENT-STORE is the seam's one service, registered as the `attachments'
service: it validates and durably commits immutable binary attachments, and it
is what the filesystem tools and the provider adapters read through.  A backend
subclasses it and implements the members a deployment can serve.

The components load in the order PACKAGE, ERRORS, TYPES, REQUEST-PROJECTION,
INDEX, ADMISSION.  ERRORS holds the one failure class and the two closed
code sets; TYPES the durable and wire vocabulary; REQUEST-PROJECTION the pure
request-image geometry; INDEX the service, its generics, and every concrete
member; ADMISSION the wire-form base64 admission, which needs the service's
generic functions and so loads last.  The two members that delegate to
ADMISSION — ATTACHMENT-STORE-ADMIT-PROMPT-CONTENT and
ATTACHMENT-STORE-ADMIT-ENCODED-FILE — are defined with it, in the file whose
functions they call.

`@deepseek-ai/dsh-brand' is not ported across this checkout: a brand is a
compile-time phantom type with no runtime counterpart, so the two identity
constructors of `brand.ts' are dropped and an attachment id is a string.  This
system depends on `cordis', `cosmokit', and `eikonal.harness.util.timeout' — the last
because the seam reads the caller's cancellation, as the original's
`signal?.throwIfAborted()' does."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "cosmokit" "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "request-projection")
                             (:file "index")
                             (:file "admission"))))
  :in-order-to ((test-op (test-op "eikonal.harness.attachment.attachment/tests"))))

(defsystem "eikonal.harness.attachment.attachment/tests"
  :description "FiveAM test suite for the attachment storage seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.attachment.attachment"
               "eikonal.harness.util.timeout"
               "cordis"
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
             (symbol-call '#:eikonal.harness.attachment.attachment/tests '#:run-tests)))
