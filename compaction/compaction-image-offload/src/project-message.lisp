;;;; project-message.lisp --- immutable application of one image/offload decision
;;;;
;;;; Port of packages/compaction/compaction-image-offload/src/project-message.ts.
;;;;
;;;; OFFLOAD-MESSAGE-IMAGES walks a message's content depth-first, counting every
;;;; image occurrence — nested tool-result blocks included, previously offloaded
;;;; ones included — and marks exactly the occurrences whose depth-first index is
;;;; selected.  The message keeps its identity; only `offloaded: true' is added to
;;;; the selected image blocks, and the answer shares every unchanged block with
;;;; the input.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A message is a plist, and `{ ...block, offloaded: true }' is a copy
;;;;     A JavaScript spread builds a fresh object sharing the untouched
;;;;     properties.  %PLIST-WITH copies the plist spine and stores the one key,
;;;;     so an unchanged block is shared by identity exactly as the original
;;;;     shares it, and `(eq projected block)' is the change test the original
;;;;     spells `projected !== block'.
;;;;   `deepFreeze' is the identity
;;;;     See EIKONAL.HARNESS.UTIL.VALUES.  The call is kept where the original makes it,
;;;;     because it names the contract that the answer is published immutably,
;;;;     and the enforcement is not something Common Lisp can provide.
;;;;   A bare `throw' is a condition class
;;;;     The two refusals are IMAGE-OFFLOAD-ALREADY-OFFLOADED-ERROR and
;;;;     IMAGE-OFFLOAD-INDEX-MISSING-ERROR in `errors.lisp', each with the
;;;;     original's wording and the offending index as a slot.
;;;;   `indexes[selected]' is guarded
;;;;     Once every selected index has been applied, `indexes[selected]' is
;;;;     `undefined' in the original and no image index can equal it; a vector
;;;;     would signal instead, so the bound is tested before the read.
;;;;   The `else if' chain is a `cond'
;;;;     A block is an image or a tool-result or neither, and the two branches are
;;;;     mutually exclusive, so a `cond' states the same three cases.

(in-package #:eikonal.harness.compaction.compaction-image-offload)

;;; ---------------------------------------------------------------------------
;;; A plist with one entry replaced
;;; ---------------------------------------------------------------------------

(defun %plist-with (plist key value)
  "A copy of PLIST with KEY holding VALUE.

The copy is what makes the returned block share every untouched entry with the
input; MESSAGE and its blocks are immutable by contract, so the copy is a spine
copy rather than a deep one."
  (let ((copy (copy-list plist)))
    (setf (getf copy key) value)
    copy))

;;; ---------------------------------------------------------------------------
;;; The depth-first projection
;;; ---------------------------------------------------------------------------

(defun offload-message-images (message indexes)
  "Project the image occurrences INDEXES selects to immutable offloaded blocks.

MESSAGE is a message projected before this decision, and INDEXES a nonempty,
strictly increasing vector of depth-first image indices.  The answer is a message
with the same identity and the same content blocks, except that each selected
image block carries `:offloaded t'; every block that did not change is shared with
MESSAGE by identity.

Signals IMAGE-OFFLOAD-ALREADY-OFFLOADED-ERROR when a selected occurrence is
already offloaded, and IMAGE-OFFLOAD-INDEX-MISSING-ERROR when a selected
occurrence does not exist."
  (let ((image-index 0)
        (selected 0))
    (labels ((visit (blocks)
               "Project every selected image occurrence among BLOCKS, in order."
               (let ((next nil))
                 (loop for index from 0 below (length blocks)
                       for block = (aref blocks index)
                       for projected =
                         (cond
                           ((eq (getf block :type) :image)
                            (let ((result block))
                              (when (and (< selected (length indexes))
                                         (= image-index (aref indexes selected)))
                                (when (eq (getf block :offloaded) t)
                                  (error 'image-offload-already-offloaded-error
                                         :index image-index))
                                (setf result (%plist-with block :offloaded t))
                                (incf selected))
                              (incf image-index)
                              result))
                           ((eq (getf block :type) :tool-result)
                            (let ((content (visit (getf block :content))))
                              (if (eq content (getf block :content))
                                  block
                                  (%plist-with block :content content))))
                           (t block))
                       do (when (or next (not (eq projected block)))
                            (unless next
                              ;; The first change is where copying starts; the
                              ;; unchanged prefix is taken whole, as `slice' does.
                              (setf next (coerce (subseq blocks 0 index) 'list)))
                            (setf next (nconc next (list projected)))))
                 (if next (coerce next 'vector) blocks))))
      (let ((content (visit (getf message :content))))
        (unless (= selected (length indexes))
          (error 'image-offload-index-missing-error :index (aref indexes selected)))
        (deep-freeze (%plist-with message :content content))))))
