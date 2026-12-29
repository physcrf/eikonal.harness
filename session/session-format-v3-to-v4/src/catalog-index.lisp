;;;; index.lisp --- the exported build-static first-party catalog value
;;;;
;;;; Port of packages/session/session-format-catalog/src/generated.ts together
;;;; with the two re-exports of its `index.ts'.  The file is generated upstream
;;;; (`scripts/gen-session-format-catalog.ts') but is one literal, so it is
;;;; ported by hand; the re-exports become this package's export list.  The value
;;;; composes the four released physical codecs plus the native v5 codec, the
;;;; three released adjacent migrations plus the native v4-to-v5 edge, and the
;;;; three current-restore callbacks into the one catalog a persistence backend
;;;; holds.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The value is renamed
;;;;     `sessionFormatCatalog''s kebab spelling collides with the seam's own
;;;;     catalog structure type; the value is `+session-format-catalog+' here.
;;;;     See `package.lisp'.
;;;;   The v1 codec is the encoder
;;;;     Upstream passes `releasedV3SessionFormatCodec' for both the codec slot
;;;;     and `currentEncoder', because one JavaScript object is both.  The seam
;;;;     splits that object into a codec and an encoder, so the encoder slot takes
;;;;     `released-v3-session-format-encoder'.
;;;;   The installed vocabulary is a predicate
;;;;     `KNOWN_SESSION_EVENT_TYPES' is a JavaScript Set read with `.has'; the
;;;;     v2-to-v3 validator takes a predicate, so this passes
;;;;     `known-session-event-type-p'.
;;;;   The v0-to-v1 edge is imported from its own package
;;;;     `sessionFormatV0ToV1' comes from @deepseek-ai/dsh-session-format-v0-to-v1
;;;;     upstream and from the sibling EIKONAL.HARNESS.SESSION.SESSION-FORMAT-V0-TO-V1 here,
;;;;     like the other two edges.

(in-package #:eikonal.harness.session.session-format-catalog)

(defun %known-vocabulary ()
  "The installed event vocabulary as the set RESTORE-RELEASED-V4-ARTIFACT reads.

Upstream's reader takes a disposable `ReadonlySet' built from the installed
vocabulary; this port's seam already holds the vocabulary as a hash table, so the
catalog passes its own instead of rebuilding the same set per restore."
  +known-session-event-types+)

(defparameter +session-format-catalog+
  (create-session-format-catalog
   :current-version +session-format-version+
   :codecs (list released-v0-session-format-codec
                 released-v1-session-format-codec
                 released-v2-session-format-codec
                 released-v3-session-format-codec
                 released-v4-session-format-codec
                 released-v5-session-format-codec)
   :current-encoder released-v5-session-format-encoder
   :migrations (list session-format-v0-to-v1
                     session-format-v1-to-v2
                     session-format-v2-to-v3
                     (create-session-format-v3-to-v4 #())
                     session-format-v4-to-v5)
   :restore-current-header
   (lambda (header)
     (assert-released-v5-header header)
     (validate-installed-current-session-header header)
     header)
   :restore-current
   (lambda (artifact)
     (let ((restored (restore-released-v5-artifact artifact (%known-vocabulary))))
       (validate-installed-current-session-artifact restored)
       restored))
   :restore-transformed-current
   (lambda (artifact)
     (restore-released-v5-artifact artifact (%known-vocabulary))))
  "The build-static first-party Session format migration catalog.

Physical codec dispatch and the complete adjacent v0-to-v5 chain, independent of
mounted plugins.  A persistence backend restores a current Session directly or
composes the unique sequence of adjacent migrations while consuming physical rows
once, and the two current-restore callbacks validate the result through the
installed Session package.  A DEFPARAMETER rather than a DEFCONSTANT because
Common Lisp compares a redefined constant by EQL and the structure this rebuilds
on reload never is.")
