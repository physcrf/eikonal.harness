;;;; retention.lisp --- ordered head/tail retention of text and whole images
;;;;
;;;; Port of `packages/spill/spill-policy/src/retention.ts'.
;;;;
;;;; One over-budget ordered content list keeps a contiguous head and tail that
;;;; fit a token budget.  Text may be cut to fit; an image never is, so space an
;;;; indivisible image cannot use stays unused.  The caller prices one block
;;;; (including its framing), which is what lets a routed model's rate decide
;;;; where the cut lands.
;;;;
;;;; Differences from the original:
;;;;
;;;;   No surrogate guard
;;;;     `textSlice' adjusts a UTF-16 cut that would split a surrogate pair.
;;;;     A Common Lisp string is a vector of characters (code points), so a cut
;;;;     between two elements never splits one; the guard has no counterpart
;;;;     rather than being dropped.
;;;;   Blocks are plists
;;;;     A retainable block is `(:type :text :text STRING)' or `(:type :image
;;;;     :attachment …)' — the port's JSON value model — so the predicates ask
;;;;     the :TYPE member rather than discriminating a TypeScript union.
;;;;   Bytes are counted in UTF-8
;;;;     `Buffer.byteLength(text, "utf8")' is what the original counts; here the
;;;;     same count comes from encoding the slice.
;;;;   The answer is a plist with vectors
;;;;     `RetainedContent' is `(:HEAD … :TAIL … :OMITTED-BYTES N
;;;;     :OMITTED-IMAGES M)', whose ends are general vectors like every other
;;;;     JSON array in this port.

(in-package #:eikonal.harness.native.spill-policy)

;;; ---------------------------------------------------------------------------
;;; Blocks
;;; ---------------------------------------------------------------------------

(defun text-block-p (block)
  "Whether BLOCK is a text block this module may cut."
  (eq (getf block :type) :text))

(defun image-block-p (block)
  "Whether BLOCK is an image block, which is never cut."
  (eq (getf block :type) :image))

(defun retainable-block-p (block)
  "Whether BLOCK is text or an image, the two kinds retention understands."
  (or (text-block-p block) (image-block-p block)))

(defun %text-of (block)
  (or (getf block :text) ""))

(defun %utf8-bytes (text)
  "TEXT's byte length once encoded as UTF-8."
  (length (sb-ext:string-to-octets text :external-format :utf-8)))

(defun %blocks-bytes (blocks)
  "The UTF-8 bytes of every text block in BLOCKS."
  (loop for block across (coerce blocks 'vector)
        when (text-block-p block)
          sum (%utf8-bytes (%text-of block))))

(defun %blocks-images (blocks)
  "The number of image blocks in BLOCKS."
  (loop for block across (coerce blocks 'vector)
        count (image-block-p block)))

(defun %text-slice (text length tail-p)
  "The first or last LENGTH characters of TEXT."
  (if tail-p
      (subseq text (max 0 (- (length text) length)))
      (subseq text 0 (min (length text) length))))

(defun %fit-text (text budget tail-p price)
  "The largest contiguous end of TEXT whose priced length fits BUDGET.

The search assumes the price is monotonic in retained length, which the caller's
per-block pricing states."
  (let ((low 0)
        (high (length text)))
    (loop while (< low high)
          do (let* ((middle (ceiling (/ (+ low high) 2)))
                    (candidate (%text-slice text middle tail-p)))
               (if (or (zerop (length candidate))
                       (<= (funcall price (list :type :text :text candidate)) budget))
                   (setf low middle)
                   (setf high (1- middle)))))
    (%text-slice text low tail-p)))

;;; ---------------------------------------------------------------------------
;;; Retention
;;; ---------------------------------------------------------------------------

(defstruct (retained-content (:constructor %make-retained-content
                                             (head tail omitted-bytes omitted-images)))
  "Retained ends and the exact quantities excluded from their original sequence.

HEAD and TAIL are vectors of retainable blocks; OMITTED-BYTES counts UTF-8 text
bytes and OMITTED-IMAGES whole images the budget could not keep."
  (head (vector) :read-only t)
  (tail (vector) :read-only t)
  (omitted-bytes 0 :read-only t)
  (omitted-images 0 :read-only t))

(defun retain-content (content budget price)
  "Retain contiguous ends of CONTENT without moving or partially retaining an image.

CONTENT is an ordered vector of retainable blocks whose total price exceeds
BUDGET; BUDGET is a non-negative integer token budget after reserving notices;
PRICE is called with one retained block and answers its model-route cost.

Each end receives half the content budget.  Unused space at an indivisible image
stays unused.  Answers a RETAINED-CONTENT.  Text pricing must be monotonic in
retained length."
  (unless (and (integerp budget) (not (minusp budget)))
    (error "retain-content: budget must be a non-negative integer (got ~s)" budget))
  (let* ((content (coerce content 'vector))
         (total (length content))
         (head '())
         (tail '())
         (first 0)
         (last (1- total))
         (head-characters 0)
         (remaining (ceiling budget 2)))
    ;; Head: whole blocks while they fit, then at most one cut text block.
    (loop while (<= first last)
          do (let* ((block (aref content first))
                    (cost (funcall price block)))
               (cond
                 ((<= cost remaining)
                  (push block head)
                  (decf remaining cost)
                  (incf first))
                 ((text-block-p block)
                  (let ((text (%fit-text (%text-of block) remaining nil price)))
                    (setf head-characters (length text))
                    (when (plusp (length text))
                      (push (list :type :text :text text) head)))
                  (return))
                 (t (return)))))
    ;; Tail: the same walk from the end.  A single text block already cut by the
    ;; head keeps only the characters the head did not take.
    (setf remaining (floor budget 2))
    (loop while (>= last first)
          do (let* ((original (aref content last))
                    (block (if (and (= last first) (text-block-p original))
                               (list :type :text
                                     :text (subseq (%text-of original)
                                                   (min head-characters
                                                        (length (%text-of original)))))
                               original))
                    (cost (funcall price block)))
               (cond
                 ((<= cost remaining)
                  (push block tail)
                  (decf remaining cost)
                  (decf last))
                 ((text-block-p block)
                  (let ((text (%fit-text (%text-of block) remaining t price)))
                    (when (plusp (length text))
                      (push (list :type :text :text text) tail)))
                  (return))
                 (t (return)))))
    (%make-retained-content
     (coerce (nreverse head) 'vector)
     (coerce (nreverse tail) 'vector)
     (- (%blocks-bytes content) (%blocks-bytes head) (%blocks-bytes tail))
     (- (%blocks-images content) (%blocks-images head) (%blocks-images tail)))))
