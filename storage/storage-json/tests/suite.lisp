;;;; suite.lisp --- the suite, its helpers, and the entry point
;;;;
;;;; The scratch-directory idiom and the reporting style are the ones
;;;; `boot/minimal-driver/tests/suite.lisp' uses: every directory a case creates
;;;; is remembered and removed by RUN-TESTS, and a leak is reported as a failure.
;;;; The comparison helper is this suite's own: a JSON object is a plist here, and
;;;; this backend's insertion order is real, but the original's Vitest `toEqual'
;;;; ignores object key order, so an order-insensitive comparison is what makes
;;;; the ported assertions assert the same thing the originals did.

(in-package #:eikonal.harness.storage.storage-json/tests)

(def-suite json-storage-suite
  :description "The JSON storage backend: the file-tree medium, both layouts, and the shared KV backend conformance suite.")

(in-suite json-storage-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it answered instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with-code (code thunk)
  "Call THUNK and answer whether it signalled a STORAGE-ERROR carrying CODE.

A different condition, or none at all, answers NIL, so a case that expects a code
fails instead of passing on the wrong refusal."
  (handler-case (progn (funcall thunk) nil)
    (storage-error (condition) (eq code (storage-error-code condition)))
    (error () nil)))

(defun object-alist (object)
  "OBJECT's entries as an EQUAL-keyed alist, ignoring order."
  (if (or (eq object +empty-object+) (null object))
      '()
      (loop for (key value) on object by #'cddr collect (cons key value))))

(defun wire-equal (a b)
  "Whether A and B are the same JSON value, ignoring object key order.

Arrays compare elementwise in order; objects compare as maps keyed by EQUAL; every
other value compares with EQUAL.  Empty tables and absent records are both NIL, so
NIL against the empty list is a match."
  (cond ((and (json-object-p a) (json-object-p b))
         (let ((aa (object-alist a))
               (bb (object-alist b)))
           (and (= (length aa) (length bb))
                (every (lambda (pair)
                         (let ((hit (assoc (car pair) bb :test #'equal)))
                           (and hit (wire-equal (cdr pair) (cdr hit)))))
                       aa))))
        ((and (vectorp a) (vectorp b) (not (stringp a)) (not (stringp b)))
         (and (= (length a) (length b))
              (every #'wire-equal a b)))
        (t (equal a b))))

(defun snapshot-table (snapshot table)
  "The records TABLE holds in SNAPSHOT, as a plist keyed by record key."
  (nth-value 0 (json-object-field (getf snapshot :tables) table)))

(defun snapshot-global (snapshot)
  "SNAPSHOT's global singleton value."
  (getf snapshot :global))

;;; ---------------------------------------------------------------------------
;;; Scratch directories and files
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that a root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %suffix ()
  "Six hexadecimal characters, enough to keep one run's scratch names apart."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-storage-json-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

(defun make-path (directory name)
  "DIRECTORY with NAME appended as one segment."
  (concatenate 'string (strip-slashes directory) "/" name))

(defun make-directory (path)
  "Create the one directory PATH."
  (sb-posix:mkdir path #o700))

(defun write-text-file (path text)
  "Write TEXT to PATH, replacing an existing file."
  (with-open-file (stream path :direction :output
                               :if-exists :supersede
                               :if-does-not-exist :create
                               :element-type 'character
                               :external-format :utf-8)
    (write-string text stream))
  (values))

(defun read-text-file (path)
  "The whole text of PATH."
  (with-open-file (stream path :direction :input
                               :element-type 'character
                               :external-format :utf-8)
    (let ((out (make-string-output-stream)))
      (loop for character = (read-char stream nil :eof)
            until (eq character :eof)
            do (write-char character out))
      (get-output-stream-string out))))

(defun move-file (from to)
  "Rename FROM to TO."
  (sb-posix:rename from to)
  (values))

(defun directory-file-names (path)
  "PATH's file names, sorted."
  (sort (mapcar #'file-namestring (uiop:directory-files (make-path path "")))
        #'string<))

(defun backup-name-p (path)
  "Whether PATH is a `<key>.json.bak.<YYYYMMDDHHmm>' backup name."
  (let ((marker ".json.bak."))
    (let ((at (search marker path :from-end t)))
      (and at
           (= (length path) (+ at (length marker) 12))
           (loop for index from (+ at (length marker)) below (length path)
                 always (digit-char-p (char path index)))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status.
Every scratch directory the run created is removed first; a leak is reported and,
when the suite itself passed, signalled too."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'json-storage-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness JSON storage Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness JSON storage test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))