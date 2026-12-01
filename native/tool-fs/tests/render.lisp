;;;; render.lisp --- the line-windowing module
;;;;
;;;; Port of `tests/read-render.spec.ts'.  Cordis-free cases over an offset/limit
;;;; window, byte caps, per-line truncation, CRLF stripping, offset-past-EOF
;;;; rejection, and the capped line buffer for newline-free giant lines — all over
;;;; a vector of decoded text chunks, so one code path serves whole-file and
;;;; streamed reads.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A chunk sequence is a vector
;;;;     The two generators (`whole', `chunked') become CHUNKED-ON-SIZE and the
;;;;     single-element vector a whole-file read passes.
;;;;   A window request is a keyword-keyed plist
;;;;     `ReadWindow' is `(:offset :limit :max-line-length :max-bytes)'.
;;;;   `rejects.toMatchObject({ code: "FS_NOT_FOUND" })' reads the code reader
;;;;     The condition is the filesystem seam's FS-ERROR, whose code
;;;;     HARNESS.ERROR.CODE answers.
;;;;   `NaN' and `Infinity' are MOST-POSITIVE-DOUBLE-FLOAT
;;;;     The narrowing cases pass three non-integers; `NaN' and `Infinity' have no
;;;;     representation in this port's JSON number model, so one non-finite float
;;;;     stands for both — INTEGERP is false for either, which is the property
;;;;     under test.

(in-package #:eikonal.harness.native.tool-fs/tests)

(in-suite fs-suite)

(defparameter *default-caps*
  (list :max-line-length +read-max-line-length+ :max-bytes +read-max-bytes+)
  "The default caps a read window applies.")

(defun read-all ()
  "A window that reads up to the default line cap."
  (list* :offset 1 :limit 2000 *default-caps*))

(defun chunked-on-size (text size)
  "TEXT split into fixed-size chunks, the streamed read shape."
  (let ((chunks '()))
    (loop for start from 0 below (length text) by size
          do (push (subseq text start (min (length text) (+ start size))) chunks))
    (coerce (nreverse chunks) 'vector)))

(defun whole (text)
  "TEXT as one chunk, the whole-file read shape."
  (vector text))

(defun big-lines (count width)
  "COUNT lines of WIDTH y characters joined by newlines."
  (format nil "~{~a~^~%~}" (loop repeat count collect (make-string width :initial-element #\y))))

;;; ---------------------------------------------------------------------------
;;; buildWindow
;;; ---------------------------------------------------------------------------

(test numbers-lines-and-reports-total-for-a-whole-file-read
  (let ((result (build-window (whole (format nil "one~%two~%three")) (read-all) "f")))
    (is (same (vector (list "number" 1 "text" "one")
                      (list "number" 2 "text" "two")
                      (list "number" 3 "text" "three"))
              (getf result :lines)))
    (is (= 3 (getf result :total-lines)))
    (is (null (getf result :truncated-by-bytes)))))

(test applies-offset-and-limit
  (let ((result (build-window (whole (format nil "one~%two~%three~%four"))
                              (list* :offset 2 :limit 2 *default-caps*) "f")))
    (is (equal '(2 3) (map 'list (lambda (line) (field line "number"))
                           (getf result :lines))))
    (is (= 4 (getf result :total-lines)))))

(test strips-crlf
  (let ((result (build-window (whole (format nil "one~c~%two~c~%" #\Return #\Return))
                              (read-all) "f")))
    (is (equal '("one" "two")
               (map 'list (lambda (line) (field line "text")) (getf result :lines))))))

(test truncates-an-over-long-line
  (let ((result (build-window (whole (make-string 3000 :initial-element #\x))
                              (read-all) "f")))
    (is (search (format nil "... (line truncated to ~d chars)" +read-max-line-length+)
                (field (aref (getf result :lines) 0) "text")))))

(test caps-output-bytes-and-reports-truncated-by-bytes
  (let ((result (build-window (whole (big-lines 2000 100)) (read-all) "f")))
    (is (eq t (getf result :truncated-by-bytes)))))

(test reads-an-empty-file-at-offset-1-as-zero-lines
  (let ((result (build-window (whole "") (read-all) "f")))
    (is (zerop (length (getf result :lines))))
    (is (= 0 (getf result :total-lines)))))

(test rejects-an-offset-past-eof
  (let ((condition (signalled
                    (lambda () (build-window (whole (format nil "one~%two"))
                                             (list* :offset 9 :limit 1 *default-caps*)
                                             "f")))))
    (is (not (null condition)))
    (is (string= "FS_NOT_FOUND" (harness.error.code condition)))))

(test flushes-a-final-line-with-no-trailing-newline
  (let ((result (build-window (whole (format nil "one~%two")) (read-all) "f")))
    (is (equal '("one" "two")
               (map 'list (lambda (line) (field line "text")) (getf result :lines))))))

(test handles-a-trailing-newline-with-no-dangling-empty-line
  (let ((result (build-window (whole (format nil "one~%two~%")) (read-all) "f")))
    (is (equal '("one" "two")
               (map 'list (lambda (line) (field line "text")) (getf result :lines))))
    (is (= 2 (getf result :total-lines)))))

(test truncates-lines-at-a-custom-max-line-length-and-names-it
  (let ((result (build-window (whole "abcdefghij")
                              (list :offset 1 :limit 10 :max-line-length 5
                                    :max-bytes +read-max-bytes+)
                              "f")))
    (is (equal "abcde... (line truncated to 5 chars)"
               (field (aref (getf result :lines) 0) "text")))))

(test caps-output-at-a-custom-max-bytes
  (let ((result (build-window (whole (format nil "aaaa~%bbbb~%cccc"))
                              (list :offset 1 :limit 10 :max-line-length 2000
                                    :max-bytes 9)
                              "f")))
    (is (equal '("aaaa" "bbbb")
               (map 'list (lambda (line) (field line "text")) (getf result :lines))))
    (is (= 3 (getf result :total-lines)))
    (is (eq t (getf result :truncated-by-bytes)))))

(test windows-identically-when-text-arrives-in-small-chunks
  (let ((result (build-window (chunked-on-size (format nil "one~%two~%three") 2)
                              (list* :offset 2 :limit 1 *default-caps*) "f")))
    (is (same (vector (list "number" 2 "text" "two")) (getf result :lines)))
    (is (= 3 (getf result :total-lines)))))

(test caps-a-newline-free-giant-line-split-across-chunks
  (let ((result (build-window (chunked-on-size (make-string 5000 :initial-element #\z)
                                               256)
                              (read-all) "f")))
    (is (search (format nil "... (line truncated to ~d chars)" +read-max-line-length+)
                (field (aref (getf result :lines) 0) "text")))))

(test caps-output-bytes-mid-stream
  (let ((result (build-window (chunked-on-size (big-lines 2000 100) 512)
                              (read-all) "f")))
    (is (= 2000 (getf result :total-lines)))
    (is (eq t (getf result :truncated-by-bytes)))))

(test flushes-a-final-newline-terminated-line-across-a-chunk-boundary
  (let ((result (build-window (chunked-on-size (format nil "one~%two~%") 3)
                              (read-all) "f")))
    (is (equal '("one" "two")
               (map 'list (lambda (line) (field line "text")) (getf result :lines))))))

;;; ---------------------------------------------------------------------------
;;; langFromPath
;;; ---------------------------------------------------------------------------

(test maps-a-known-extension-to-its-language-hint-case-insensitively
  (is (equal "ts" (lang-from-path "src/a.ts")))
  (is (equal "tsx" (lang-from-path "src/a.TSX")))
  (is (equal "js" (lang-from-path "/abs/module.mjs")))
  (is (equal "yaml" (lang-from-path "conf.yml")))
  (is (equal "md" (lang-from-path "README.md"))))

(test reads-the-extension-after-the-last-path-segment-and-last-dot
  (is (null (lang-from-path "a.py.bak")))
  (is (null (lang-from-path "archive.tar.gz")))
  (is (null (lang-from-path "/dir.py/plain")))
  (is (equal "rs" (lang-from-path "C:\\src\\main.rs"))))

(test returns-nil-for-a-dotfile-an-extensionless-name-and-an-unknown-extension
  (is (null (lang-from-path ".gitignore")))
  (is (null (lang-from-path "/etc/hosts")))
  (is (null (lang-from-path "data.unknownext")))
  (is (null (lang-from-path "trailingdot."))))

(test returns-nil-for-a-filename-whose-extension-is-an-object-prototype-key
  (is (null (lang-from-path "foo.constructor")))
  (is (null (lang-from-path "foo.__proto__")))
  (is (null (lang-from-path "foo.toString")))
  (is (null (lang-from-path "foo.hasOwnProperty"))))

;;; ---------------------------------------------------------------------------
;;; readMetaFromMeta
;;; ---------------------------------------------------------------------------

(defparameter *good-meta*
  (list "path" "/abs/a.ts" "offset" 1
        "lines" (vector (list "number" 1 "text" "x"))
        "totalLines" 1 "lang" "ts")
  "A well-formed read window.")

(test narrows-a-well-formed-read-meta-with-and-without-a-lang-hint
  (is (same *good-meta* (read-meta-from-meta *good-meta*)))
  (let ((no-lang (list "path" "/abs/a" "offset" 1 "lines" (vector) "totalLines" 0)))
    (is (same no-lang (read-meta-from-meta no-lang)))))

(test narrows-an-empty-window-at-a-positive-offset
  (let ((empty (list "path" "/abs/a" "offset" 5 "lines" (vector) "totalLines" 9)))
    (is (same empty (read-meta-from-meta empty)))))

(test returns-nil-for-absent-non-object-or-array-meta
  (is (null (read-meta-from-meta nil)))
  (is (null (read-meta-from-meta 'null)))
  (is (null (read-meta-from-meta "nope")))
  (is (null (read-meta-from-meta (vector *good-meta*)))))

(test returns-nil-when-a-field-is-missing-or-the-wrong-type
  (is (null (read-meta-from-meta (list* "path" 5 (rest *good-meta*)))))
  (is (null (read-meta-from-meta (list "path" "/abs/a.ts" "offset" "1"
                                       "lines" (vector) "totalLines" 1))))
  (is (null (read-meta-from-meta (list "path" "/abs/a.ts" "offset" 1
                                       "lines" (vector) "totalLines" "1"))))
  (is (null (read-meta-from-meta (list "path" "/abs/a.ts" "offset" 1
                                       "lines" "nope" "totalLines" 1))))
  (is (null (read-meta-from-meta
             (list "path" "/abs/a.ts" "offset" 1 "totalLines" 1
                   "lines" (vector (list "number" "1" "text" "x"))))))
  (is (null (read-meta-from-meta
             (list "path" "/abs/a.ts" "offset" 1 "totalLines" 1
                   "lines" (vector (list "number" 1))))))
  (is (null (read-meta-from-meta
             (list "path" "/abs/a.ts" "offset" 1 "totalLines" 1
                   "lines" (vector 'null)))))
  (is (null (read-meta-from-meta (list "path" "/abs/a.ts" "offset" 1
                                       "lines" (vector) "totalLines" 1 "lang" 5)))))

(test rejects-an-offset-that-is-not-a-1-based-integer
  (is (null (read-meta-from-meta (list "path" "/abs/a" "offset" 0
                                       "lines" (vector) "totalLines" 1))))
  (is (null (read-meta-from-meta (list "path" "/abs/a" "offset" 1.5
                                       "lines" (vector) "totalLines" 2))))
  (is (null (read-meta-from-meta
             (list "path" "/abs/a" "offset" most-positive-double-float
                   "lines" (vector) "totalLines" 1)))))

(test rejects-a-first-line-number-below-offset
  (is (null (read-meta-from-meta
             (list "path" "/abs/a" "offset" 2
                   "lines" (vector (list "number" 1 "text" "x")) "totalLines" 2)))))

(test rejects-a-line-number-that-is-not-a-1-based-integer
  (is (null (read-meta-from-meta
             (list "path" "/abs/a" "offset" 1
                   "lines" (vector (list "number" 0 "text" "x")) "totalLines" 1))))
  (is (null (read-meta-from-meta
             (list "path" "/abs/a" "offset" 1
                   "lines" (vector (list "number" 1.5 "text" "x")) "totalLines" 2))))
  (is (null (read-meta-from-meta
             (list "path" "/abs/a" "offset" 1
                   "lines" (vector (list "number" most-positive-double-float "text" "x"))
                   "totalLines" 1)))))

(test rejects-a-total-lines-that-is-not-a-non-negative-integer
  (is (null (read-meta-from-meta (list "path" "/abs/a" "offset" 1
                                       "lines" (vector) "totalLines" -1))))
  (is (null (read-meta-from-meta (list "path" "/abs/a" "offset" 1
                                       "lines" (vector) "totalLines" 1.5)))))

(test rejects-lines-that-do-not-strictly-increase-or-exceed-total-lines
  (let ((two (list "path" "/abs/a" "offset" 1 "lang" "ts")))
    (is (null (read-meta-from-meta
               (append two (list "lines" (vector (list "number" 1 "text" "a")
                                                 (list "number" 1 "text" "b"))
                                 "totalLines" 2)))))
    (is (null (read-meta-from-meta
               (append two (list "lines" (vector (list "number" 2 "text" "b")
                                                 (list "number" 1 "text" "a"))
                                 "totalLines" 2)))))
    (is (null (read-meta-from-meta
               (append two (list "lines" (vector (list "number" 3 "text" "c"))
                                 "totalLines" 2)))))))

;;; ---------------------------------------------------------------------------
;;; formatReadOutput
;;; ---------------------------------------------------------------------------

(defparameter *base-outcome*
  (list :offset 1 :lines (vector (list "number" 1 "text" "x")) :total-lines 1)
  "The one-line outcome the footer variants extend.")

(test format-reports-a-byte-capped-read
  (is (search "(Output capped. Showing lines 1-1. Use offset=2 to continue.)"
              (format-read-output "/f" (list* :total-lines 99
                                              :truncated-by-bytes t
                                              *base-outcome*)))))

(test format-reports-a-more-remaining-page
  (is (search "(Showing lines 1-1 of 99. Use offset=2 to continue.)"
              (format-read-output "/f" (list* :total-lines 99 *base-outcome*)))))

(test format-reports-end-of-file
  (is (search "(End of file - total 1 lines)" (format-read-output "/f" *base-outcome*))))

(test format-renders-an-empty-file-as-just-the-footer
  (let ((out (format-read-output "/f" (list :offset 1 :lines (vector) :total-lines 0))))
    (is (search "(End of file - total 0 lines)" out))
    (is (not (search ": " out)))))
