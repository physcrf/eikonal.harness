;;;; package.lisp --- package definition
;;;;
;;;; Port of packages/session/session-format-catalog.  Upstream this is one npm
;;;; package whose `index.ts` is four lines: a re-export of the generated
;;;; `sessionFormatCatalog` value and a re-export of
;;;; `SessionFormatUnsupportedMigrationError` from the session-format seam.  A
;;;; Common Lisp package has an export list instead of an `index.ts`, so there is
;;;; no separate entry file and the re-export is an `:import-from` plus an
;;;; `:export` of the seam's condition.
;;;;
;;;; The headline value is renamed.  Upstream calls it `sessionFormatCatalog',
;;;; whose kebab spelling `session-format-catalog' is already the name of the
;;;; seam's own catalog structure type in EIKONAL.HARNESS.SESSION.SESSION-FORMAT.  The two
;;;; would be confusable to a reader even though they live in different packages,
;;;; so the exported value is `+session-format-catalog+' — a DEFPARAMETER, the
;;;; reading EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD records for its
;;;; `+image-offload-projection+'.
;;;;
;;;; The two `current.ts` validators and the message-projection value are
;;;; exported.  Upstream's `index.ts` re-exports neither, but the ported specs
;;;; reach `current.ts` and `message-projections.ts` directly, and a Common Lisp
;;;; package is the single namespace those spec files would import from, so the
;;;; names they use are on the surface here exactly as the sibling packages
;;;; export their module internals for their own ported specs.
;;;;
;;;; The v0-to-v1 edge is imported, not restated.  The catalog composes three
;;;; adjacent migrations, and upstream imports that edge from
;;;; @deepseek-ai/dsh-session-format-v0-to-v1, so this package imports
;;;; `session-format-v0-to-v1' from the sibling port alongside the released
;;;; codecs and the v3 validators it already took from it.

(defpackage #:eikonal.harness.session.session-format-catalog
  (:use #:cl)
  (:import-from #:eikonal.harness.session.session-format
                #:session-format-unsupported-migration-error
                #:create-session-format-catalog
                #:session-format-catalog-current-version
                #:session-format-catalog-read-header
                #:session-format-catalog-create-restore
                #:session-format-catalog-encode-current-header
                #:session-format-catalog-encode-current-event
                #:session-format-restore-decode-row
                #:session-format-restore-finish)
  (:import-from #:eikonal.harness.session.session-format-v0-to-v1
                #:released-v0-session-format-codec
                #:released-v1-session-format-codec
                #:session-format-v0-to-v1)
  (:import-from #:eikonal.harness.session.session-format-v1-to-v2
                #:released-v2-session-format-codec
                #:released-v2-session-format-encoder
                #:session-format-v1-to-v2)
  (:import-from #:eikonal.harness.session.session-format-v2-to-v3
                #:released-v3-session-format-codec
                #:released-v3-session-format-encoder
                #:session-format-v2-to-v3
                #:assert-released-v3-header
                #:restore-released-v3-artifact)
  (:import-from #:eikonal.harness.session.session-format-v3-to-v4
                #:released-v4-session-format-codec
                #:released-v4-session-format-encoder
                #:released-v5-session-format-codec
                #:released-v5-session-format-encoder
                #:session-format-v4-to-v5
                #:create-session-format-v3-to-v4
                #:restore-released-v4-artifact
                #:restore-released-v5-artifact
                #:assert-released-v4-header
                #:assert-released-v5-header)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:+known-session-event-types+
                #:session-from-restore
                #:session-header-id
                #:session-log-offset
                #:known-session-event-type-p
                #:make-projection-list)
  (:import-from #:eikonal.harness.native.compaction-image-offload
                #:+image-offload-projection+)
  (:export
   ;; the composed catalog value, renamed from the seam's structure type
   #:+session-format-catalog+

   ;; the seam's unsupported-migration condition, re-exported
   #:session-format-unsupported-migration-error

   ;; the two current-artifact validators
   #:validate-installed-current-session-header
   #:validate-installed-current-session-artifact

   ;; the installed interpretation definitions
   #:+current-session-message-projections+

   ;; the refusals this package authors itself
   #:session-format-catalog-error
   #:session-format-catalog-error-code
   #:installed-session-format-version-error
   #:installed-session-format-version-error-expected
   #:installed-session-format-version-error-actual))
