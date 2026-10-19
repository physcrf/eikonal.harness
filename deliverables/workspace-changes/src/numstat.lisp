;;;; numstat.lisp --- parsing `git diff-tree --numstat -z'
;;;;
;;;; Port of `packages/deliverables/workspace-changes/src/numstat.ts'.  The recorder reads
;;;; one turn's changed files from git's NUL-terminated numstat output; this is the parser
;;;; that turns it into records, and the place a truncated output is refused.
;;;;
;;;; Differences from the original:
;;;;   A record is a plist
;;;;     `(:path … [:old-path …] :added N :deleted N :binary B)'.  Paths are slash-separated
;;;;     and relative to the repository root, exactly as git prints them.
;;;;   Counts must parse
;;;;     The original's `Number(added)' would accept `NaN' silently.  A count that is not an
;;;;     integer is a malformed record here, because a summary with `NaN' lines is worse
;;;;     than a refused one.

(in-package #:eikonal.harness.deliverables.workspace-changes)

(defun %split-nul (output)
  "OUTPUT split on NUL, with the trailing empty element kept."
  (let ((fields '())
        (start 0))
    (loop for position = (position #\Null output :start start)
          do (if position
                 (progn (push (subseq output start position) fields)
                        (setf start (1+ position)))
                 (progn (push (subseq output start) fields)
                        (return (nreverse fields)))))))

(defun %integer-field (text record)
  (handler-case (parse-integer text)
    (error ()
      (error "malformed numstat record: ~a" record))))

(defun parse-numstat (output)
  "OUTPUT parsed into records, in git's order.

A rename record carries an empty path followed by the old and new paths.  Every record
has two tab separators (a file name may contain its own tabs), and the whole output is
NUL-terminated: a missing terminator means the output was truncated, which is a refusal
rather than a partial listing."
  (unless (and (stringp output) (plusp (length output))
               (char= (char output (1- (length output))) #\Null))
    (error "numstat output is not NUL-terminated"))
  (let ((queue (%split-nul output))
        (entries '()))
    ;; The split leaves one empty field after the final NUL.
    (setf queue (butlast queue))
    (loop while queue
          do (let* ((record (pop queue))
                    (first-tab (position #\Tab record))
                    (second-tab (and first-tab (position #\Tab record :start (1+ first-tab)))))
               (unless second-tab
                 (error "malformed numstat record: ~a" record))
               (let* ((added-text (subseq record 0 first-tab))
                      (deleted-text (subseq record (1+ first-tab) second-tab))
                      (path (subseq record (1+ second-tab)))
                      (old-path nil)
                      (target path))
                 (when (equal target "")
                   (setf old-path (pop queue))
                   (setf target (pop queue))
                   (when (or (null old-path) (null target))
                     (error "malformed numstat rename record")))
                 (let ((binary (equal added-text "-")))
                   (push (append (list :path target)
                                 (when old-path (list :old-path old-path))
                                 (list :added (if binary 0 (%integer-field added-text record))
                                       :deleted (if binary 0 (%integer-field deleted-text record))
                                       :binary binary))
                         entries)))))
    (nreverse entries)))

;;; Accessors, so a consumer reads a record without depending on its shape.

(defun numstat-entry-path (entry) (getf entry :path))
(defun numstat-entry-old-path (entry) (getf entry :old-path))
(defun numstat-entry-added (entry) (getf entry :added))
(defun numstat-entry-deleted (entry) (getf entry :deleted))
(defun numstat-entry-binary-p (entry) (and (getf entry :binary) t))

(defun numstat-totals (entries)
  "The added and deleted line totals over ENTRIES.

Binary files contribute zero: git reports them as `-', and a summary that guessed a line
count for them would be wrong on every request."
  (let ((added 0) (deleted 0))
    (dolist (entry entries)
      (incf added (getf entry :added))
      (incf deleted (getf entry :deleted)))
    (list :added added :deleted deleted)))
