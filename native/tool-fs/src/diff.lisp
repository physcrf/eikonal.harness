;;;; diff.lisp --- result-time contextual diff presentation for write and edit
;;;;
;;;; Port of `fs/tool-fs/src/diff.ts'.  Storage returns before/after text; this
;;;; model-facing layer derives one three-line-context card per applied hunk,
;;;; plus the defensive narrowing of the persisted meta.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The `diff' npm package is replaced by a local Myers diff
;;;;     Upstream calls `structuredPatch("", "", before, after, undefined,
;;;;     undefined, { context: 3 })' from `diff'.  This repository has no such
;;;;     dependency, so the minimal algorithm the package's own specs assert is
;;;;     ported instead: a line-level Myers O(ND) shortest edit script
;;;;     (MYERS-SCRIPT) grouped into unified-diff hunks with DIFF-CONTEXT
;;;;     surrounding lines (HUNK-RANGES).  The observable contract the specs pin —
;;;;     one FileDiff per applied hunk, `oldText: null' for a pure insertion,
;;;;     no trailing-newline marker leaking into a block, three context lines —
;;;;     is what the local algorithm reproduces; a text whose only content is
;;;;     newlines splits to zero lines here where jsdiff's tokenizer keeps one
;;;;     empty line, which no case observes.
;;;;   A diff is a string-keyed plist
;;;;     `FileDiff' is persisted JSON, so its keys stay the wire spellings
;;;;     (`"path"', `"oldText"', `"newText"').

(in-package #:eikonal.harness.native.tool-fs)

(declaim (inline %diff-plain-array-p))
(defun %diff-plain-array-p (value)
  "Whether VALUE is a general vector, this model's JSON array."
  (and (vectorp value) (eq (array-element-type value) t)))

;;; ---------------------------------------------------------------------------
;;; The line basis
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +diff-context+ 3
  :test #'equalp
  :documentation "Context lines shown on each side of an applied hunk.")

(defun %split-diff-lines (text)
  "TEXT's lines, the original's `value.replace(/\\n$/, \"\").split(\"\\n\")'.

An empty TEXT has no lines, which is what makes a pure insertion report
`oldText: null' rather than one empty line."
  (if (zerop (length text))
      #()
      (let* ((body (if (char= (char text (1- (length text))) #\Newline)
                       (subseq text 0 (1- (length text)))
                       text))
             (lines '())
             (start 0))
        (loop for index from 0 below (length body)
              when (char= (char body index) #\Newline)
                do (push (subseq body start index) lines)
                   (setf start (1+ index)))
        (push (subseq body start) lines)
        (coerce (nreverse lines) 'vector))))

;;; ---------------------------------------------------------------------------
;;; Myers shortest edit script
;;; ---------------------------------------------------------------------------

(defun %myers-forward (a b)
  "The Myers forward pass over line vectors A and B.

Answers two values: the list of V snapshots (most recent first, one per completed
depth) and the depth at which the two sequences were reconciled."
  ;; Two empty inputs reconcile at depth 0 with no script, but V would hold the
  ;; single cell 0 and the k = -d probe at depth 0 reads V[1].  The not-found
  ;; sentinel is what %MYERS-SCRIPT maps to the empty script, which is the empty
  ;; hunk list the original's `structuredPatch("","","","")' answers.
  (when (zerop (+ (length a) (length b)))
    (return-from %myers-forward (values '() -1)))
  (let* ((n (length a))
         (m (length b))
         (max (+ n m))
         (offset max)
         (v (make-array (1+ (* 2 max)) :initial-element 0))
         (trace '()))
    (block found
      (loop for d from 0 to max
            do (loop for k from (- d) to d by 2
                     do (let* ((kk (+ k offset))
                               (x (cond ((= k (- d)) (aref v (1+ kk)))
                                        ((= k d) (1+ (aref v (1- kk))))
                                        ((< (aref v (1- kk)) (aref v (1+ kk)))
                                         (aref v (1+ kk)))
                                        (t (1+ (aref v (1- kk))))))
                               (y (- x k)))
                          (loop while (and (< x n) (< y m)
                                           (equal (aref a x) (aref b y)))
                                do (incf x) (incf y))
                          (setf (aref v kk) x)
                          (when (and (>= x n) (>= y m))
                            (setf trace (cons (copy-seq v) trace))
                            (return-from found (values trace d)))))
               (setf trace (cons (copy-seq v) trace)))
      (values trace -1))))

(defun %myers-script (a b)
  "A shortest line edit script between vectors A and B, in forward order.

Each op is `(:equal AI BI)', `(:delete AI)', or `(:insert BI)'."
  (multiple-value-bind (trace depth) (%myers-forward a b)
    (if (minusp depth)
        '()
        (let ((offset (+ (length a) (length b)))
              (ops '())
              (x (length a))
              (y (length b)))
          (loop for d from depth downto 0
                do (let* ((v (nth (- depth d) trace))
                          (k (- x y))
                          (prev-k (if (or (= k (- d))
                                          (and (/= k d)
                                               (< (aref v (+ (1- k) offset))
                                                  (aref v (+ (1+ k) offset)))))
                                      (1+ k)
                                      (1- k)))
                          (prev-x (aref v (+ prev-k offset)))
                          (prev-y (- prev-x prev-k)))
                     (loop while (and (> x prev-x) (> y prev-y))
                           do (push (list :equal (1- x) (1- y)) ops)
                              (decf x) (decf y))
                     (when (plusp d)
                       (push (if (= x prev-x)
                                 (list :insert (1- y))
                                 (list :delete (1- x)))
                             ops))
                     (setf x prev-x y prev-y)))
          ops))))

;;; ---------------------------------------------------------------------------
;;; Grouping the script into hunks
;;; ---------------------------------------------------------------------------

(defun %hunk-ranges (ops context)
  "The `(first-change . last-change)' op-index ranges of OPS, one per hunk.

Two changes separated by at most `2 * CONTEXT' unchanged ops fold into one hunk,
which is the unified-diff grouping DIFF-CONTEXT describes."
  (let ((n (length ops))
        (ranges '())
        (i 0))
    (loop while (< i n)
          do (if (eq (car (nth i ops)) :equal)
                 (incf i)
                 (let ((start i)
                       (last-change i)
                       (j i))
                   (loop while (< j n)
                         do (if (not (eq (car (nth j ops)) :equal))
                                (progn (setf last-change j) (incf j))
                                (let ((k j))
                                  (loop while (and (< k n)
                                                   (eq (car (nth k ops)) :equal))
                                        do (incf k))
                                  (if (and (< k n) (<= (- k j) (* 2 context)))
                                      (setf j k)
                                      (return)))))
                   (setf ranges (cons (cons start last-change) ranges)
                         i (1+ last-change)))))
    (nreverse ranges)))

(defun %hunk-diff (a b ops start end context previous-end)
  "One FileDiff for the hunk covering ops START..END, widened by CONTEXT eq ops."
  (let* ((left (max (1+ (or previous-end -1))
                    (- start (min context start))))
         (right (min (1- (length ops)) (+ end context)))
         (old-lines '())
         (new-lines '()))
    (loop for index from left to right
          for op = (nth index ops)
          do (case (car op)
               (:equal (let ((line (aref a (second op))))
                         (push line old-lines)
                         (push line new-lines)))
               (:delete (push (aref a (second op)) old-lines))
               (:insert (push (aref b (second op)) new-lines))))
    (list "path" nil
          "oldText" (if old-lines
                        (format nil "~{~a~^~%~}" (nreverse old-lines))
                        'null)
          "newText" (format nil "~{~a~^~%~}" (nreverse new-lines)))))

(defun compute-hunk-diffs (path before after)
  "Compute one FileDiff per hunk between BEFORE and AFTER.

Each carries the applied change plus DIFF-CONTEXT context lines.  Pure insertions
use `oldText: null', patch-only no-newline markers are never produced, and
scattered replacements remain separate hunks.  Answers a vector in file order,
empty when the texts are identical."
  (let* ((a (%split-diff-lines before))
         (b (%split-diff-lines after))
         (ops (%myers-script a b))
         (ranges (%hunk-ranges ops +diff-context+))
         (diffs '())
         (previous-end -1))
    (dolist (range ranges)
      (let ((diff (%hunk-diff a b ops (car range) (cdr range)
                              +diff-context+ previous-end)))
        (setf (getf diff "path") path)
        (setf previous-end (cdr range))
        (push diff diffs)))
    (coerce (nreverse diffs) 'vector)))

;;; ---------------------------------------------------------------------------
;;; Defensive narrowing from opaque meta
;;; ---------------------------------------------------------------------------

(defun is-file-diff (value)
  "Whether VALUE is a valid FileDiff."
  (and (consp value)
       (json-object-p value)
       (let ((path (json-object-field value "path"))
             (old-text (json-object-field value "oldText"))
             (new-text (json-object-field value "newText")))
         (and (stringp path)
              (or (json-null-p old-text) (stringp old-text))
              (stringp new-text)))))

(defun diffs-from-meta (meta)
  "Narrow opaque live or replayed result META to non-empty file diffs, or NIL.

Malformed metadata answers NIL so presentation can fall back instead of throwing
during replay of an older or hand-edited log."
  (when (and (consp meta) (json-object-p meta))
    (let ((diffs (json-object-field meta "diffs")))
      (when (and (%diff-plain-array-p diffs)
                 (plusp (length diffs))
                 (every #'is-file-diff diffs))
        diffs))))
