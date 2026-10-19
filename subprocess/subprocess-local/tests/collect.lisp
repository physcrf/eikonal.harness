;;;; collect.lisp --- the bounded tail collector and its spill file
;;;;
;;;; Port of the `output' specs in `subprocess/subprocess-local/tests'.  A
;;;; collector is built directly here rather than through a launch, because the
;;;; chunking arithmetic is what these cases pin: a real command's chunking is
;;;; the kernel's, and the original's specs drive the collector the same way.

(in-package #:eikonal.harness.subprocess.subprocess-local/tests)

(in-suite subprocess-local-suite)

(defun make-collector (max-bytes spill-max-bytes spill-dir
                       &optional (label "stdout"))
  "A collector over SPILL-DIR, with MAX-BYTES retained and SPILL-MAX-BYTES spilled."
  (make-instance 'output-collector
                 :max-bytes max-bytes
                 :max-spill-bytes spill-max-bytes
                 :label label
                 :spill-dir spill-dir))

(defun seal-collector (collector)
  "Close COLLECTOR's spill file the way settlement does, so a case can read it."
  (eikonal.harness.subprocess.subprocess-local::%seal-spill collector)
  collector)

(defun directory-entries (directory)
  "DIRECTORY's ordinary entries, which for a spill directory are files only.

The trailing separator is not decoration.  UIOP reads a bare directory
namestring as a file pattern under its parent, so without it this answers the
parent's entries rather than DIRECTORY's."
  (uiop:directory-files (concatenate 'string (strip-slashes directory) "/")))

;;; ---------------------------------------------------------------------------
;;; The retained window
;;; ---------------------------------------------------------------------------

(test a-stream-within-the-cap-is-retained-whole
  (let* ((directory (make-scratch-dir))
         (collector (make-collector 100 nil directory)))
    (collector-push collector (octets "hello"))
    (collector-push collector (octets "world"))
    (let ((read (subprocess-output-reader-read-from collector 0)))
      (is (string= "helloworld" (getf read :text)))
      (is (= 10 (getf read :next-offset)))
      (is (null (getf read :lossy)))
      (is (null (getf read :spill-path)))
      ;; nothing overflowed, so no spill file was ever considered
      (is (null (directory-entries directory))))))

(test a-tail-of-unequal-chunks-is-assembled-at-the-right-offsets
  ;; Every fixture above pushes chunks of equal length, which is exactly the shape
  ;; that hides a mis-stepped offset: with equal lengths the wrong arithmetic
  ;; answers the right number, so the retained tail was assembled wrong for every
  ;; real command — whose chunks are the kernel's, and unequal.
  (let* ((directory (make-scratch-dir))
         (collector (make-collector 100 nil directory)))
    (collector-push collector (octets "ab"))
    (collector-push collector (octets "cde"))
    (collector-push collector (octets "f"))
    (let ((read (subprocess-output-reader-read-from collector 0)))
      (is (string= "abcdef" (getf read :text)))
      (is (= 6 (getf read :next-offset)))
      (is (null (getf read :lossy)))))
  ;; The same arithmetic serves the window left after the head is dropped.  The
  ;; collector drops whole chunks, so a 4-byte cap over `ab'/'cde'/'f' keeps
  ;; `cdef' — the last two chunks — and reports the stream's own total offset.
  (let ((collector (make-collector 4 nil (make-scratch-dir))))
    (collector-push collector (octets "ab"))
    (collector-push collector (octets "cde"))
    (collector-push collector (octets "f"))
    (let ((read (subprocess-output-reader-read-from collector 0)))
      (is (string= "cdef" (getf read :text)))
      (is (= 6 (getf read :next-offset))))))

(test an-overflowing-stream-keeps-its-tail-and-reports-the-gap
  (let ((collector (make-collector 5 nil (make-scratch-dir))))
    (collector-push collector (octets "abcde"))
    (collector-push collector (octets "fghij"))
    (is (= 10 (eikonal.harness.subprocess.subprocess-local::%collector-total collector)))
    (let ((first (subprocess-output-reader-read-from collector 0)))
      (is (string= "fghij" (getf first :text)))
      (is (= 10 (getf first :next-offset)))
      (is (getf first :lossy))
      ;; The settled truncation fact the original's `finalize' answers with its
      ;; private `dropped' flag is this read's `:lossy': a drop makes TOTAL
      ;; exceed the retained octet count, and nothing else can.
      (is (= 5 (eikonal.harness.subprocess.subprocess-local::%collector-bytes collector)))
      (is (eq (getf first :lossy)
              (> (eikonal.harness.subprocess.subprocess-local::%collector-total collector)
                 (eikonal.harness.subprocess.subprocess-local::%collector-bytes collector)))))
    ;; a read inside the retained window loses nothing
    (let ((inside (subprocess-output-reader-read-from collector 5)))
      (is (string= "fghij" (getf inside :text)))
      (is (null (getf inside :lossy))))
    (let ((later (subprocess-output-reader-read-from collector 7)))
      (is (string= "hij" (getf later :text))))
    ;; a read at the end is empty and is not a loss
    (let ((end (subprocess-output-reader-read-from collector 10)))
      (is (string= "" (getf end :text)))
      (is (null (getf end :lossy))))))

(test the-retained-window-is-byte-exact-when-one-chunk-crosses-the-cap
  (let ((collector (make-collector 5 nil (make-scratch-dir))))
    (collector-push collector (octets "abcdefgh"))
    (let ((read (subprocess-output-reader-read-from collector 0)))
      (is (string= "defgh" (getf read :text)))
      (is (= 8 (getf read :next-offset)))
      (is (getf read :lossy)))))

(test reading-is-non-consuming-so-two-readers-do-not-eat-one-anothers-output
  (let ((collector (make-collector 100 nil (make-scratch-dir))))
    (collector-push collector (octets "abcde"))
    (collector-push collector (octets "fghij"))
    (is (string= "abcdefghij" (getf (subprocess-output-reader-read-from collector 0)
                                    :text)))
    (is (string= "abcdefghij" (getf (subprocess-output-reader-read-from collector 0)
                                    :text)))
    (is (string= "fghij" (getf (subprocess-output-reader-read-from collector 5)
                               :text)))))

;;; ---------------------------------------------------------------------------
;;; The spill file
;;; ---------------------------------------------------------------------------

(test a-spill-file-carries-the-whole-stream-including-chunks-already-collected
  (let* ((directory (make-scratch-dir))
         (collector (make-collector 5 1000 directory)))
    (collector-push collector (octets "abc"))
    (collector-push collector (octets "defghij"))
    (seal-collector collector)
    (let ((read (subprocess-output-reader-read-from collector 0)))
      (is (string= "fghij" (getf read :text)))
      (is (getf read :lossy))
      (let ((path (getf read :spill-path)))
        (is (stringp path))
        (is (string= directory
                     (subseq path 0 (length directory))))
        (is (string= "-stdout.log" (subseq path (- (length path) 11))))
        (is (string= "abcdefghij" (read-text-file path)))
        ;; the file is owner-only, exactly as the original's `0o600' intends
        (is (= #o600 (permission-bits path)))))))

(test an-over-cap-stream-discards-its-incomplete-spill
  "An incomplete spill would look like the whole output, so a stream that grows
past the spill cap drops the file and keeps only the in-memory tail."
  (let* ((directory (make-scratch-dir))
         (collector (make-collector 5 6 directory)))
    (collector-push collector (octets "abc"))
    (collector-push collector (octets "defghij"))
    (seal-collector collector)
    (let ((read (subprocess-output-reader-read-from collector 0)))
      (is (string= "fghij" (getf read :text)))
      (is (getf read :lossy))
      (is (null (getf read :spill-path))))
    (is (null (directory-entries directory)))))

(test push-counts-the-whole-stream-even-when-the-head-is-dropped
  (let ((collector (make-collector 4 nil (make-scratch-dir))))
    (collector-push collector (octets "abc"))
    (collector-push collector (octets "defg"))
    (collector-push collector (octets "hi"))
    (is (= 9 (eikonal.harness.subprocess.subprocess-local::%collector-total collector)))
    (is (= 9 (getf (subprocess-output-reader-read-from collector 0) :next-offset)))))

;;; ---------------------------------------------------------------------------
;;; Decoding
;;; ---------------------------------------------------------------------------

(test a-valid-multibyte-sequence-round-trips-through-the-reader
  (let* ((text (coerce (list #\h (code-char 233) #\l #\l #\o) 'string))
         (collector (make-collector 100 nil (make-scratch-dir))))
    (collector-push collector (octets text))
    (is (string= text (getf (subprocess-output-reader-read-from collector 0) :text)))))

(test octets-that-are-not-utf-8-decode-with-a-replacement-character
  (let ((collector (make-collector 100 nil (make-scratch-dir))))
    (collector-push collector (make-array 1 :element-type '(unsigned-byte 8)
                                            :initial-element #xFF))
    (let ((text (getf (subprocess-output-reader-read-from collector 0) :text)))
      (is (plusp (length text)))
      (is (char= (code-char #xFFFD) (char text 0))))))

;;; ---------------------------------------------------------------------------
;;; The private spill directory
;;; ---------------------------------------------------------------------------

(test the-private-spill-directory-is-owner-only-unique-and-memoized
  (let ((directory (private-spill-dir)))
    (is (char= #\/ (char directory 0)))
    (is (search "dsh-subprocess-" directory))
    (is (sb-posix:s-isdir (sb-posix:stat-mode (sb-posix:stat directory))))
    (is (= #o700 (permission-bits directory)))
    ;; the second call answers the same directory rather than making another
    (is (string= directory (private-spill-dir)))))

(test a-caller-supplied-spill-directory-is-preferred-to-the-private-one
  (let ((directory (make-scratch-dir)))
    (is (string= directory
                 (prepare-managed-process-binding (list :spill-dir directory))))))
