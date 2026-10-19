;;;; errors.lisp --- the refusals the pure image-offload half authors
;;;;
;;;; Port of the bare `throw new Error('image/offload: …')' sites of
;;;; packages/compaction/compaction-image-offload/src (project-message.ts and
;;;; projection.ts).  Every one of the original's throws carries no type, so the
;;;; only thing a caller can match is the `image/offload` prefix and the text
;;;; after it.  Each refusal therefore gets a class here on one base that keeps
;;;; the code readable — the reading EIKONAL.HARNESS.CORE.SESSION and EIKONAL.HARNESS.STORAGE.STORAGE-DOMAIN
;;;; record for theirs — and every report reproduces the original's wording
;;;; exactly, because that text is what a caller matches with `search' and what a
;;;; surface renders.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  IMAGE-OFFLOAD-ERROR-CODE is the
;;;;     programmatic tag on the pattern SESSION-ERROR-CODE and DOMAIN-ERROR-CODE
;;;;     already set; no caller parses a report.
;;;;   Fields are slots, and the report is derived
;;;;     The original interpolates the offending index or sequence number at the
;;;;     throw site.  It is a slot here and the report is computed from it, so a
;;;;     report cannot disagree with its own data, which is the reading every
;;;;     condition family in this port takes.
;;;;   The base reports only the code
;;;;     The original's untagged Error reports its interpolated message.  A base
;;;;     condition has no such message of its own, so it reports the code; every
;;;;     subclass that is ever signalled states its own report.

(in-package #:eikonal.harness.compaction.compaction-image-offload)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition image-offload-error (error)
  ((code :initarg :code :reader image-offload-error-code))
  (:documentation
   "Base for every refusal the pure image-offload half authors itself.

CODE is the stable discriminant a caller routes on — `:already-offloaded',
`:index-missing', `:invalid-data', and the rest.  Every subclass reports the
wording the original threw at the same site.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (image-offload-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Applying one decision to a message (project-message.ts)
;;; ---------------------------------------------------------------------------

(define-condition image-offload-already-offloaded-error (image-offload-error)
  ((index :initarg :index :reader image-offload-already-offloaded-error-index))
  (:default-initargs :code :already-offloaded)
  (:documentation
   "A selected occurrence is already offloaded, so the decision would apply twice.
INDEX is the depth-first image index that was selected.")
  (:report (lambda (condition stream)
             (format stream "image/offload: image index ~d is already offloaded"
                     (image-offload-already-offloaded-error-index condition)))))

(define-condition image-offload-index-missing-error (image-offload-error)
  ((index :initarg :index :reader image-offload-index-missing-error-index))
  (:default-initargs :code :index-missing)
  (:documentation
   "A selected occurrence does not exist in the message, so the decision names
more images than the message carries.  INDEX is the first selected index the
message did not provide.")
  (:report (lambda (condition stream)
             (format stream "image/offload: image index ~d does not exist"
                     (image-offload-index-missing-error-index condition)))))

;;; ---------------------------------------------------------------------------
;;; Validating one decision (projection.ts)
;;; ---------------------------------------------------------------------------

(define-condition image-offload-data-error (image-offload-error)
  ()
  (:default-initargs :code :invalid-data)
  (:documentation
   "An `image/offload' payload is not exactly `{ targets: [...nonempty] }'.
The decision's own payload shape is refused as a whole before any target is read.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "image/offload: data must contain a nonempty targets array"
                           stream))))

(define-condition image-offload-target-shape-error (image-offload-error)
  ()
  (:default-initargs :code :invalid-target)
  (:documentation
   "One target is not exactly `{ seq, imageIndexes: [...nonempty] }' with a
canonical sequence and occurrence index.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "image/offload: each target must contain a seq and nonempty imageIndexes"
                           stream))))

(define-condition image-offload-duplicate-seq-error (image-offload-error)
  ((seq :initarg :seq :reader image-offload-duplicate-seq-error-seq))
  (:default-initargs :code :duplicate-target-seq)
  (:documentation
   "Two targets name the same current-message event, so the decision would apply
twice to one message.  SEQ is the sequence number named twice.")
  (:report (lambda (condition stream)
             (format stream "image/offload: duplicate target seq ~d"
                     (image-offload-duplicate-seq-error-seq condition)))))

(define-condition image-offload-not-current-node-error (image-offload-error)
  ((seq :initarg :seq :reader image-offload-not-current-node-error-seq))
  (:default-initargs :code :target-not-current-surface-node)
  (:documentation
   "A target names an event that is not on the current surface, so the decision
would apply to a message the model no longer sees.  SEQ is the sequence number.")
  (:report (lambda (condition stream)
             (format stream "image/offload: target seq ~d is not a current surface node"
                     (image-offload-not-current-node-error-seq condition)))))

(define-condition image-offload-target-type-error (image-offload-error)
  ((seq :initarg :seq :reader image-offload-target-type-error-seq))
  (:default-initargs :code :target-not-message-event)
  (:documentation
   "A target names a surface node that produces no input message — an assistant
message, or a system prompt — so no image occurrence could be selected there.
SEQ is the sequence number.")
  (:report (lambda (condition stream)
             (format stream "image/offload: target seq ~d must be user/message or tool/result"
                     (image-offload-target-type-error-seq condition)))))

(define-condition image-offload-indexes-error (image-offload-error)
  ()
  (:default-initargs :code :indexes-not-increasing)
  (:documentation
   "An `imageIndexes' list is not strictly increasing non-negative safe integers,
so a depth-first walk could not apply it in order.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "image/offload: imageIndexes must be strictly increasing non-negative safe integers"
                           stream))))
