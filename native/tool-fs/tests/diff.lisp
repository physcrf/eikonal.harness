;;;; diff.lisp --- the result-time contextual-diff computation
;;;;
;;;; Port of `tests/diff.spec.ts'.  The pure before/after to FileDiff hunk builder
;;;; and the defensive meta narrowing.  These pin the exact hunk reconstruction
;;;; (context lines, multi-hunk replace_all, pure insertion/deletion, no-op) that
;;;; UIs render.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A FileDiff is a string-keyed plist
;;;;     `FileDiff' is persisted JSON, so the expected hunks spell `"path"',
;;;;     `"oldText"', and `"newText"' and a null replacement is the symbol `NULL'.

(in-package #:eikonal.harness.native.tool-fs/tests)

(in-suite fs-suite)

(defun numbered-lines (count)
  "COUNT lines named line1..lineN, each newline-terminated."
  (format nil "~{~a~^~%~}~%"
          (loop for index from 1 to count collect (format nil "line~d" index))))

(defun split-on-newline (text)
  "TEXT split on newlines, keeping empty lines."
  (let ((lines '())
        (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) #\Newline)
            do (push (subseq text start index) lines)
               (setf start (1+ index)))
    (push (subseq text start) lines)
    (nreverse lines)))

(defun replace-first (text old new)
  "TEXT with its first OLD replaced by NEW."
  (let ((at (search old text)))
    (concatenate 'string (subseq text 0 at) new (subseq text (+ at (length old))))))

;;; ---------------------------------------------------------------------------
;;; computeHunkDiffs
;;; ---------------------------------------------------------------------------

(test a-single-line-change-yields-one-hunk-with-context-lines-on-both-sides
  (let* ((before (numbered-lines 8))
         (after (replace-first before "line4" "CHANGED"))
         (diffs (compute-hunk-diffs "f.txt" before after)))
    (is (same (vector (list "path" "f.txt"
                            "oldText" (format nil "line1~%line2~%line3~%line4~%line5~%line6~%line7")
                            "newText" (format nil "line1~%line2~%line3~%CHANGED~%line5~%line6~%line7")))
              diffs))))

(test a-scattered-replace-all-yields-one-filediff-per-hunk
  (let* ((before (numbered-lines 20))
         (after (replace-first (replace-first before "line3" "A") "line16" "B"))
         (diffs (compute-hunk-diffs "f.txt" before after)))
    (is (= 2 (length diffs)))
    (is (equal "f.txt" (field (aref diffs 0) "path")))
    (is (search "line3" (field (aref diffs 0) "oldText")))
    (is (search "A" (field (aref diffs 0) "newText")))
    (is (search "line16" (field (aref diffs 1) "oldText")))
    (is (search "B" (field (aref diffs 1) "newText")))
    (is (not (search "B" (field (aref diffs 0) "newText"))))
    (is (not (search "A" (field (aref diffs 1) "newText"))))))

(test identical-before-and-after-yields-no-hunks
  (is (same (vector) (compute-hunk-diffs "f.txt" (format nil "same~%") (format nil "same~%")))))

(test a-pure-insertion-into-empty-content-reports-oldtext-null
  (is (same (vector (list "path" "f.txt" "oldText" 'null "newText" "brand new"))
            (compute-hunk-diffs "f.txt" "" (format nil "brand new~%")))))

(test both-sides-empty-yields-no-hunks
  ;; Overwriting an existing zero-byte file with empty content is a real write:
  ;; the Myers pass used to index a one-cell V out of bounds, so the write tool
  ;; reported a failed presentation projection after the file was already written.
  (is (same (vector) (compute-hunk-diffs "f.txt" "" ""))))

(test a-pure-deletion-of-the-whole-file-reports-newtext-empty
  (is (same (vector (list "path" "f.txt" "oldText" "gone" "newText" ""))
            (compute-hunk-diffs "f.txt" (format nil "gone~%") ""))))

(test drops-the-no-newline-marker-from-a-no-trailing-newline-change
  (let ((diffs (compute-hunk-diffs "f.txt" "x" "y")))
    (is (same (vector (list "path" "f.txt" "oldText" "x" "newText" "y")) diffs))
    (is (not (search "\\" (field (aref diffs 0) "oldText"))))
    (is (not (search "\\" (field (aref diffs 0) "newText"))))))

(test uses-three-surrounding-lines
  (is (= 3 +diff-context+))
  (let* ((before (numbered-lines 20))
         (after (replace-first before "line10" "CHANGED"))
         (diff (aref (compute-hunk-diffs "f.txt" before after) 0))
         (old-lines (split-on-newline (field diff "oldText"))))
    (is (= 7 (length old-lines)))
    (is (= 7 (length (split-on-newline (field diff "newText")))))
    (is (equal "line7" (first old-lines)))))

;;; ---------------------------------------------------------------------------
;;; diffsFromMeta
;;; ---------------------------------------------------------------------------

(defparameter *good-diffs*
  (list "diffs" (vector (list "path" "f.txt" "oldText" "a" "newText" "b")))
  "A well-formed `{ diffs }' payload.")

(test narrows-a-well-formed-diffs-payload
  (is (same (vector (list "path" "f.txt" "oldText" "a" "newText" "b"))
            (diffs-from-meta *good-diffs*))))

(test accepts-a-diff-whose-oldtext-is-null
  (let ((meta (list "diffs" (vector (list "path" "f.txt" "oldText" 'null "newText" "x")))))
    (is (same (field meta "diffs") (diffs-from-meta meta)))))

(test rejects-absent-non-object-or-array-meta
  (is (null (diffs-from-meta nil)))
  (is (null (diffs-from-meta 'null)))
  (is (null (diffs-from-meta "nope")))
  (is (null (diffs-from-meta (vector)))))

(test rejects-a-missing-empty-or-non-array-diffs-field
  (is (null (diffs-from-meta '())))
  (is (null (diffs-from-meta (list "diffs" (vector)))))
  (is (null (diffs-from-meta (list "diffs" "x"))))
  (is (null (diffs-from-meta (list "diffs" 'null)))))

(test rejects-a-diffs-array-containing-a-malformed-entry
  (is (null (diffs-from-meta (list "diffs" (vector (list "path" "f.txt" "oldText" "a"))))))
  (is (null (diffs-from-meta (list "diffs" (vector (list "path" 1 "oldText" "a" "newText" "b"))))))
  (is (null (diffs-from-meta (list "diffs" (vector (list "path" "f" "oldText" 5 "newText" "b"))))))
  (is (null (diffs-from-meta (list "diffs" (vector (list "path" "f" "oldText" "a" "newText" 7))))))
  (is (null (diffs-from-meta (list "diffs" (vector 'null)))))
  (is (null (diffs-from-meta (list "diffs" (vector "x")))))
  (is (null (diffs-from-meta (list "diffs" (vector (vector)))))))
