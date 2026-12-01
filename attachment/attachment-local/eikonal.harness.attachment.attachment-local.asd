(defsystem "eikonal.harness.attachment.attachment-local"
  :description "Common Lisp port of the local content-addressed attachment backend"
  :long-description
  "Port of @deepseek-ai/dsh-attachment-local from TypeScript to Common Lisp.

One content-addressed tree below `$DSH_HOME/attachments/v1` holds immutable
normalized images and verbatim files, published by staged write, fsync, hard link,
digest-verified deduplication, read-only mode, and directory fsync; request-image
variants live in a cache beside it.  References are content addressed by SHA-256,
so two equal uploads share one object and a stored object is verified against its
reference on every read.

One part of the original is not ported, and it is recorded as a boundary: the
native image library `sharp`.  This port introduces no external binary, so every
path that needs one — decoding and metadata probing, normalization, and
request-image derivation — refuses through a dedicated condition whose code is the
storage-fault code the original would have reported, while everything that does
not need it is implemented in full: the verbatim file store, the immutable-object
publication protocol, the normalization pass-through judgement, the encoding
ladder's judgement, the request-image identity, and the deployment limits.  See
src/index.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.attachment.attachment" "eikonal.harness.util.atomic-write" "eikonal.harness.util.crypto"
               "eikonal.harness.util.home-paths" "eikonal.harness.util.json" "eikonal.harness.util.timeout"
               "schemastery" "cordis")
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
  :in-order-to ((test-op (test-op "eikonal.harness.attachment.attachment-local/tests"))))

(defsystem "eikonal.harness.attachment.attachment-local/tests"
  :description "FiveAM test suite for the local attachment backend Common Lisp port"
  :depends-on ("eikonal.harness.attachment.attachment-local" "fiveam")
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
             (symbol-call '#:eikonal.harness.attachment.attachment-local/tests '#:run-tests)))
