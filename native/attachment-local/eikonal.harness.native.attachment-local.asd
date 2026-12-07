(defsystem "eikonal.harness.native.attachment-local"
  :description "The local content-addressed attachment backend as a native service"
  :long-description
  "Port of attachment/attachment-local.  One content-addressed tree below
`$DSH_HOME/attachments/v1' holds immutable normalized images and verbatim files,
published by staged write, fsync, hard link, digest-verified deduplication,
read-only mode, and directory fsync; request-image variants live in a cache beside
it.  References are content addressed by SHA-256, so two equal uploads share one
object and a stored object is verified against its reference on every read.

The plugin tail becomes a native service: the row's configuration is a constructor
argument, ACTIVATE validates and resolves it into the roots, the frozen limits,
the normalization policy, and the compression limiter, and DEACTIVATE withdraws
whatever ACTIVATE started in reverse.  The legacy provider packaged an
ATTACHMENT-STORE subclass, so the seam's protocol methods are specialized here on
the native class instead: a consumer keeps calling the seam's functions on the
object the tree provides under
EIKONAL.HARNESS.NATIVE.ATTACHMENT:+ATTACHMENTS-SERVICE-NAME+ and changes no import.

One part of the original is not ported, and it is recorded as a boundary: the
native image library `sharp'.  This port introduces no external binary, so every
path that needs one — decoding and metadata probing, normalization, and
request-image derivation — refuses through a dedicated condition whose code is the
storage-fault code the original would have reported, while everything that does
not need it is implemented in full: the verbatim file store, the immutable-object
publication protocol, the normalization pass-through judgement, the encoding
ladder's judgement, the request-image identity, and the deployment limits.  See
src/index.lisp for the rest.

The components load in the order PACKAGE, ERRORS, SHA256, LADDER, IMAGE,
NORMALIZATION, REQUEST-IMAGE, STORE, FILE-STORE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.attachment"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.workspace-path")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "sha256")
                             (:file "ladder")
                             (:file "image")
                             (:file "normalization")
                             (:file "request-image")
                             (:file "store")
                             (:file "file-store")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.attachment-local/tests"))))

(defsystem "eikonal.harness.native.attachment-local/tests"
  :description "FiveAM suite for the native local attachment backend"
  :depends-on ("eikonal.harness.native.attachment-local"
               "eikonal.harness.native.service"

               "eikonal.harness.native.host"
               "fiveam"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "sha256")
                             (:file "ladder")
                             (:file "store")
                             (:file "file-store")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.attachment-local/tests '#:run-tests)))
