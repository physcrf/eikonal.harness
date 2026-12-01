;;;; apply.lisp --- applying parsed hunks to text, without I/O
;;;;
;;;; Port of `packages/fs/fs-patch/src/apply.ts', adapted from Codex
;;;; rust-v0.158.0 `NormalizeToLf' (seek_sequence.rs / file_update.rs).
;;;;
;;;; Differences from the original:
;;;;   The result is a plist
;;;;     `(:ok t :after TEXT)' or `(:ok nil :failure PLIST)'.  A match failure is
;;;;     a value, not an exception, so a caller can collect every file's failure
;;;;     the way the original's callers do.
;;;;   All searches use the original text
;;;;     A failed search answers no partial text; the replacements are applied
;;;;     only after every hunk matched, in source order, which is what makes the
;;;;     four normalization passes a search aid rather than a rewrite.

(in-package #:eikonal.harness.fs.fs-patch)

(defun %trim-leading (value)
  "VALUE without leading whitespace, trailing whitespace untouched."
  (string-left-trim +whitespace+ value))

(defun %normalize-punctuation (value)
  "VALUE trimmed on both ends, with the punctuation the original folds unified.

Dashes, single and double quotes, and the several Unicode spaces a model emits
instead of ASCII are folded to their ASCII counterparts, which is how a patch
quoted from formatted text still lands."
  (let ((trimmed (%trim value)))
    (coerce
     (map 'list
          (lambda (character)
            (let ((code (char-code character)))
              (cond
                ((or (<= #x2010 code #x2015) (= code #x2212)) #\-)
                ((<= #x2018 code #x201B) #\')
                ((<= #x201C code #x201F) #\")
                ((or (= code #x00A0) (<= #x2002 code #x200A)
                     (= code #x202F) (= code #x205F) (= code #x3000))
                 #\Space)
                (t character))))
          trimmed)
     'string)))

(defparameter +match-passes+
  (list #'identity #'%trim-end #'%trim #'%normalize-punctuation)
  "The normalization passes the original tries, in order, per search.

A parameter rather than a constant: the value holds function objects, which are
not equal under EQUALP on a reload (a recompiled function is a new object), and
the initializer would have to call the functions at compile time.")

(defun %seek-sequence (lines pattern start eof)
  "Index where PATTERN occurs in LINES at or after START, or NIL.

EOF makes the search start at the tail candidate only, which is what
`NormalizeToLf' checks last; PATTERN is tried verbatim and then through each
normalization pass, and the first pass that matches wins."
  (block seek
    (cond
      ((null pattern) (return-from seek start))
      ((> (length pattern) (length lines)) (return-from seek nil)))
    (let* ((last (- (length lines) (length pattern)))
           (first (if eof last start)))
      (dolist (normalize +match-passes+ nil)
        (let ((expected (map 'vector normalize pattern)))
          (loop for index from first to last
                do (when (loop for offset from 0 below (length pattern)
                               always (string= (funcall normalize
                                                         (aref lines (+ index offset)))
                                               (aref expected offset)))
                     (return-from seek index)))))
      nil)))

(defun %split-text-lines (text)
  "TEXT's lines, without the empty element a trailing newline leaves."
  (let ((lines (coerce (%split-lines text) 'vector)))
    (if (and (plusp (length lines))
             (string= "" (aref lines (1- (length lines)))))
        (subseq lines 0 (1- (length lines)))
        lines)))

(defun %failure (hunk stage start pattern)
  (list :ok nil
        :failure (list :hunk-line-number (patch-hunk-line-number hunk)
                       :stage stage
                       :search-start start
                       :pattern (copy-list pattern))))

(defun apply-hunks (before hunks)
  "Apply HUNKS to BEFORE, answering the complete new text or the first failure.

BEFORE must already be LF-normalized: the caller owns line-ending handling, as in
the original.  HUNKS are PATCH-HUNK values from PARSE-PATCH, in patch order.
Answers `(:ok t :after TEXT)' or `(:ok nil :failure (:hunk-line-number N :stage
:context|:old-lines :search-start I :pattern LINES))'.  A successful, nonempty
result ends in a newline, including text that was initially unterminated."
  (let* ((original (%split-text-lines before))
         (replacements '())
         (line-index 0)
         (failed nil))
    (block hunks
      (dolist (hunk hunks)
        (let ((context (patch-hunk-context hunk)))
          (when context
            (let ((found (%seek-sequence original (list context) line-index nil)))
              (unless found
                (setf failed (%failure hunk :context line-index (list context)))
                (return-from hunks nil))
              (setf line-index (1+ found)))))
        (if (null (patch-hunk-old-lines hunk))
            ;; An insertion only, at the end of the original text.
            (let ((start (if (and (plusp (length original))
                                  (string= "" (aref original (1- (length original)))))
                             (1- (length original))
                             (length original))))
              (push (list start 0 (copy-list (patch-hunk-new-lines hunk))) replacements))
            (let* ((pattern (copy-list (patch-hunk-old-lines hunk)))
                   (new-lines (copy-list (patch-hunk-new-lines hunk)))
                   (eof (patch-hunk-is-end-of-file-p hunk))
                   (found (%seek-sequence original pattern line-index eof)))
              (when (and (null found) (string= "" (car (last pattern))))
                (setf pattern (butlast pattern))
                (when (and new-lines (string= "" (car (last new-lines))))
                  (setf new-lines (butlast new-lines)))
                (setf found (%seek-sequence original pattern line-index eof)))
              (unless found
                (setf failed (%failure hunk :old-lines line-index
                                       (patch-hunk-old-lines hunk)))
                (return-from hunks nil))
              (push (list found (length pattern) new-lines) replacements)
              (setf line-index (+ found (length pattern)))))))
    (when failed
      (return-from apply-hunks failed))
    (let* ((ordered (stable-sort (nreverse replacements)
                                 #'< :key (lambda (replacement) (first replacement))))
           (lines original))
      (dolist (replacement (reverse ordered))
        (destructuring-bind (start old-length new-lines) replacement
          (setf lines (concatenate 'vector
                                   (subseq lines 0 start)
                                   (coerce new-lines 'vector)
                                   (subseq lines (+ start old-length))))))
      (unless (and (plusp (length lines))
                   (string= "" (aref lines (1- (length lines)))))
        (setf lines (concatenate 'vector lines (vector ""))))
      (list :ok t :after (format nil "~{~a~^~%~}" (coerce lines 'list))))))
