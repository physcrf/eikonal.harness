;;;; package.lisp --- package definition
;;;;
;;;; Port of packages/session/session-format-v1-to-v2.  Upstream this is one npm
;;;; package whose `index.ts' is seven lines: one re-export of the released-v1
;;;; codec, `export *' over the codec, dispositions, and migration files, and two
;;;; explicit re-exports from validation.  A Common Lisp package has an export
;;;; list instead of an `index.ts', so there is no `index.lisp'.
;;;;
;;;; The list below is that entry point's surface.  Two additions are this port's
;;;; own.  `released-v2-session-format-encoder' is needed because the seam splits
;;;; what upstream is one frozen object implementing both `SessionFormatCodec'
;;;; and `SessionFormatCurrentEncoder' into a codec structure and an encoder
;;;; structure; a caller that wants to write v2 headers or rows uses the encoder.
;;;; And the object, key, and presence helpers the three runtime files share live
;;;; in `helpers.lisp' rather than being re-stated in each, because the sibling
;;;; v0-to-v1 package keeps its own under those same private names and does not
;;;; export them.
;;;;
;;;; Three names the module uses internally are deliberately not exported:
;;;; `released-v2-record', `assert-released-v2-keys', and
;;;; `assert-released-v2-physical-artifact' are called by this package's own
;;;; validators and by the testing helper the ported specs carry, and the
;;;; original's `index.ts' does not re-export them either.

(defpackage #:eikonal.harness.session.session-format-v1-to-v2
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.native.llm
                #:make-assistant-stream-accumulator
                #:accumulator-push
                #:accumulator-snapshot)
  (:import-from #:eikonal.harness.session.session-format
                #:session-format-error
                #:session-format-unsupported-migration-error
                #:session-format-count
                #:session-format-safe-integer
                #:snapshot-session-format-json
                #:is-session-format-json-object
                #:emit-event
                #:define-session-format-migration
                #:make-session-format-migration
                #:make-session-format-migration-stage
                #:make-session-format-codec
                #:make-session-format-artifact-decoder
                #:make-session-format-current-encoder
                #:session-format-event-run-expand
                #:session-format-event-run-first-seq
                #:session-format-event-run-event-count)
  (:import-from #:eikonal.harness.session.session-format-v0-to-v1
                #:+released-v0-event-dispositions+
                #:released-v0-event-disposition
                #:define-released-payload-disposition
                #:is-released-assistant-chunk-run
                #:released-assistant-chunk-run-turn
                #:released-assistant-chunk-run-step
                #:released-assistant-chunk-run-last-seq
                #:released-assistant-chunk-run-last-time
                #:released-assistant-chunk-run-stream
                #:released-v1-session-format-codec
                #:assert-released-event-payload
                #:assert-released-v1-header
                #:assert-released-artifact-relationships)
  (:export
   ;; the released-v1 codec this package re-exports
   #:released-v1-session-format-codec

   ;; the frozen released-v2 physical codec and its encoder
   #:released-v2-session-format-codec
   #:released-v2-session-format-encoder

   ;; the frozen released-v2 event inventory
   #:+released-v2-event-dispositions+
   #:+released-v2-event-types+

   ;; the adjacent v1-to-v2 migration and the logical validators
   #:session-format-v1-to-v2
   #:assert-released-v2-header
   #:restore-released-v2-artifact))
