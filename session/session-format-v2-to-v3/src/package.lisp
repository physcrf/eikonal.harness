;;;; package.lisp --- package definition
;;;;
;;;; Port of packages/session/session-format-v2-to-v3.  Upstream this is one npm
;;;; package whose `index.ts' is six lines: one re-export of the released-v2
;;;; codec, and `export *' over the codec, migration, and validation files.  A
;;;; Common Lisp package has an export list instead of an `index.ts', so there is
;;;; no `index.lisp'.
;;;;
;;;; The list below is that entry point's surface.  One addition is this port's
;;;; own: `released-v3-session-format-encoder' is needed because the seam splits
;;;; what upstream is one frozen object implementing both `SessionFormatCodec'
;;;; and `SessionFormatCurrentEncoder' into a codec structure and an encoder
;;;; structure, exactly as the sibling v1-to-v2 port does, so a caller that wants
;;;; to write v3 headers or rows uses the encoder.
;;;;
;;;; Names the modules use internally are deliberately not exported, matching the
;;;; original's `index.ts': `assert-event', `remap-event',
;;;; `canonicalize-transformed-event', `assert-v3-event', and
;;;; `assert-v3-structural-row' are called by this package's own files and by the
;;;; testing helper the ported specs carry, and the original re-exports none of
;;;; them.

(defpackage #:eikonal.harness.session.session-format-v2-to-v3
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-stringify)
  (:import-from #:eikonal.harness.session.session-format
                #:session-format-error
                #:session-format-unsupported-migration-error
                #:session-format-count
                #:session-format-safe-integer
                #:snapshot-session-format-json
                #:is-session-format-json-object
                #:emit-event
                #:emit-run
                #:define-session-format-migration
                #:make-session-format-migration
                #:make-session-format-migration-stage
                #:make-session-format-codec
                #:make-session-format-artifact-decoder
                #:make-session-format-current-encoder
                #:session-format-artifact-decoder-header
                #:session-format-artifact-decoder-decode-row
                #:session-format-artifact-decoder-finish
                #:session-format-codec-decode-header
                #:session-format-codec-create-decoder
                #:session-format-current-encoder-encode-header
                #:session-format-current-encoder-encode-event
                #:session-format-event-run-expand)
  (:import-from #:eikonal.harness.session.session-format-v1-to-v2
                #:released-v2-session-format-codec
                #:released-v2-session-format-encoder
                #:released-v2-event-disposition
                #:assert-released-v2-header
                #:restore-released-v2-artifact)
  (:import-from #:eikonal.harness.session.session-format-v0-to-v1
                #:assert-released-payload-semantics
                #:assert-released-surface-metadata)
  (:export
   ;; the released-v2 codec this package re-exports
   #:released-v2-session-format-codec

   ;; the released-v3 physical codec and its encoder
   #:released-v3-session-format-codec
   #:released-v3-session-format-encoder

   ;; the two V3 admission entry points
   #:assert-v3-row-admission
   #:assert-v3-event-admission

   ;; the logical validator and the adjacent migration
   #:assert-released-v3-header
   #:restore-released-v3-artifact
   #:session-format-v2-to-v3))
