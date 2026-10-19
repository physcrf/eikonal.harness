;;;; buffer.lisp --- the bounded scrollback's contract
;;;;
;;;; Port of `terminal-bash/tests/session-buffer.spec.ts'.  The original states
;;;; most of its cases against a hand-written reference buffer — an eager
;;;; string-append with the same line-first, then byte-tail algorithm its comment
;;;; says it deliberately retains — and this file keeps that comparison, because it
;;;; is the strongest statement the original makes about the ported buffer.  What is
;;;; dropped is the UTF-16 half: every case that feeds lone surrogate halves through
;;;; the buffer's private fields is dropped, because a Common Lisp string holds
;;;; characters and the decoder that feeds this one never produces a surrogate.
;;;;
;;;; The session-level cases in that same spec (decoding split UTF-8 before byte
;;;; eviction, the 4 MiB retention limit, coalesced-node rollovers) are in
;;;; SESSION.LISP, where the terminal they need lives.

(in-package #:eikonal.harness.terminal.terminal-bash/tests)

(in-suite terminal-bash-suite)

;;; ---------------------------------------------------------------------------
;;; The reference the original states its cases against
;;; ---------------------------------------------------------------------------

(defun reference-tail (text max-bytes)
  "TEXT's longest whole-character suffix within MAX-BYTES, and whether it was cut."
  (if (<= (utf8-length text) max-bytes)
      (values text nil)
      (let ((index (length text))
            (bytes 0))
        (loop while (plusp index)
              do (let ((width (utf8-length-of-char (char text (1- index)))))
                   (when (> (+ bytes width) max-bytes) (return))
                   (incf bytes width)
                   (decf index)))
        (values (subseq text index) t))))

(defun reference-lines (text)
  "TEXT's lines, in order."
  (let ((lines '()) (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) #\Newline)
            do (push (subseq text start index) lines)
               (setf start (1+ index)))
    (push (subseq text start) lines)
    (nreverse lines)))

(defun reference-join (lines)
  "LINES joined by single newlines."
  (with-output-to-string (out)
    (loop for (line . rest) on lines
          do (write-string line out)
             (when rest (write-char #\Newline out)))))

(defclass reference-buffer ()
  ((text :initform "" :accessor reference-text)
   (truncated :initform nil :accessor reference-truncated)
   (max-bytes :initarg :max-bytes :reader reference-max-bytes)
   (max-lines :initarg :max-lines :initform nil :reader reference-max-lines))
  (:documentation
   "The original's `ReferenceBuffer': an eager string with the same two caps.

Appending concatenates, the line cap keeps the last MAX-LINES lines, and the byte
cap keeps the longest whole-character tail — which is the algorithm the ported
buffer's eviction loop has to agree with."))

(defmethod reference-append ((buffer reference-buffer) chunk)
  (unless (zerop (length chunk))
    (setf (reference-text buffer) (concatenate 'string (reference-text buffer) chunk))
    (let ((max-lines (reference-max-lines buffer)))
      (when max-lines
        (let ((lines (reference-lines (reference-text buffer))))
          (when (> (length lines) max-lines)
            (setf (reference-text buffer) (reference-join (last lines max-lines))
                  (reference-truncated buffer) t)))))
    (multiple-value-bind (text truncated)
        (reference-tail (reference-text buffer) (reference-max-bytes buffer))
      (setf (reference-text buffer) text
            (reference-truncated buffer) (or (reference-truncated buffer) truncated)))))

(defmethod reference-snapshot ((buffer reference-buffer))
  (list :text (reference-text buffer) :truncated (reference-truncated buffer)))

(defmethod reference-consume ((buffer reference-buffer))
  (prog1 (list :delta (reference-text buffer) :truncated (reference-truncated buffer))
    (setf (reference-text buffer) ""
          (reference-truncated buffer) nil)))

(defun deterministic-chunks (alphabet count)
  "COUNT chunks drawn deterministically from ALPHABET, the original's own generator."
  (let ((state #x12345678)
        (chunks '()))
    (dotimes (index count)
      (setf state (logand (+ (* state 1664525) 1013904223) #xFFFFFFFF))
      (push (nth (mod state (length alphabet)) alphabet) chunks))
    (nreverse chunks)))

(defun reference-alphabet ()
  "The chunk alphabet the original draws from, minus the lone-surrogate entries."
  (list "a" "bc" (string #\Newline) (format nil "~%~%")
        "界" "😀" "éz" "" (format nil "long line~%end~%")))

(defun retained (buffer)
  "BUFFER's retained text and truncation flag as one record."
  (list :text (bounded-text-buffer-snapshot buffer)
        :truncated (and (bounded-text-buffer-truncated-p buffer) t)))

;;; ---------------------------------------------------------------------------
;;; Measurement
;;; ---------------------------------------------------------------------------

(test measures-utf8-width-per-character
  (is (= 1 (utf8-length-of-char #\a)))
  (is (= 2 (utf8-length-of-char (code-char #xE9))))
  (is (= 3 (utf8-length-of-char (code-char #x754C))))
  (is (= 4 (utf8-length-of-char (code-char #x1F600))))
  (is (= 4 (utf8-length "😀")))
  (is (= 6 (utf8-length "ab😀"))))

(test takes-the-longest-whole-character-tail
  (multiple-value-bind (text truncated) (utf8-tail "abc界😀" 5)
    (is (string= "😀" text))
    (is (not (null truncated))))
  (multiple-value-bind (text truncated) (utf8-tail "abc" 5)
    (is (string= "abc" text))
    (is (null truncated)))
  ;; Fewer bytes than the final character needs leaves it off entirely.
  (multiple-value-bind (text truncated) (utf8-tail "a界" 2)
    (is (string= "" text))
    (is (not (null truncated)))))

;;; ---------------------------------------------------------------------------
;;; The caps
;;; ---------------------------------------------------------------------------

(test counts-trailing-empty-lines-and-keeps-truncation-sticky
  (let ((buffer (make-bounded-text-buffer :max-bytes 64 :max-lines 3)))
    (bounded-text-buffer-append buffer (format nil "a~%b~%"))
    (is (equal (list :text (format nil "a~%b~%") :truncated nil) (retained buffer)))
    (bounded-text-buffer-append buffer (string #\Newline))
    (is (equal (list :text (format nil "b~%~%") :truncated t) (retained buffer)))
    ;; An empty append neither changes the text nor clears the flag.
    (bounded-text-buffer-append buffer "")
    (bounded-text-buffer-append buffer "c")
    (is (equal (list :text (format nil "b~%~%c") :truncated t) (retained buffer)))
    (is (equal (list :delta (format nil "b~%~%c") :truncated t)
               (bounded-text-buffer-consume buffer)))
    (is (equal (list :text "" :truncated nil) (retained buffer)))))

(test enforces-a-byte-cap-by-whole-characters
  (let ((buffer (make-bounded-text-buffer :max-bytes 11)))
    (bounded-text-buffer-append buffer "abc")
    ;; The same three octets arrive split, as a decoder would deliver them.
    (bounded-text-buffer-append buffer "界")
    (bounded-text-buffer-append buffer "😀é")
    (bounded-text-buffer-append buffer "z")
    (is (string= "c界😀éz" (bounded-text-buffer-snapshot buffer)))
    (is (bounded-text-buffer-truncated-p buffer))
    ;; An oversized multibyte chunk keeps only what fits, from the end.
    (bounded-text-buffer-append buffer (concatenate 'string
                                                    (make-string 1000 :initial-element #\界)
                                                    "😀éEND"))
    (is (string= "😀éEND" (bounded-text-buffer-snapshot buffer)))
    (is (equal (list :delta "😀éEND" :truncated t)
               (bounded-text-buffer-consume buffer)))
    (is (equal (list :delta "" :truncated nil)
               (bounded-text-buffer-consume buffer)))))

(test consumes-its-truncation-independently-of-retained-text
  (let ((buffer (make-bounded-text-buffer :max-bytes 5)))
    (dotimes (round 4)
      (bounded-text-buffer-append buffer "123456")
      (is (equal (list :delta "23456" :truncated t)
                 (bounded-text-buffer-consume buffer)))
      (is (equal (list :delta "" :truncated nil)
                 (bounded-text-buffer-consume buffer)))
      (bounded-text-buffer-append buffer "é")
      (is (equal (list :delta "é" :truncated nil)
                 (bounded-text-buffer-consume buffer))))))

;;; ---------------------------------------------------------------------------
;;; Agreement with the reference
;;; ---------------------------------------------------------------------------

(test matches-the-reference-buffer-across-cap-combinations
  ;; Each triple is the original's own: max bytes, one-read bytes (unused here),
  ;; and max lines.
  (dolist (caps '((1 1 1) (17 7 3) (64 13 5)))
    (destructuring-bind (max-bytes max-read-bytes max-lines) caps
      (declare (ignore max-read-bytes))
      (let ((buffer (make-bounded-text-buffer :max-bytes max-bytes :max-lines max-lines))
            (reference (make-instance 'reference-buffer
                                      :max-bytes max-bytes :max-lines max-lines)))
        (loop for chunk in (deterministic-chunks (reference-alphabet) 200)
              for index from 0
              do (bounded-text-buffer-append buffer chunk)
                 (reference-append reference chunk)
                 (is (equal (reference-snapshot reference) (retained buffer)))
                 (when (zerop (mod index 7))
                   (is (equal (reference-consume reference)
                              (bounded-text-buffer-consume buffer)))))
        (is (equal (reference-consume reference)
                   (bounded-text-buffer-consume buffer)))))))

(test retains-tiny-chunks-through-many-compactions
  ;; Ten thousand one-character appends under a five-thousand-byte cap: the
  ;; retained region is copied forward repeatedly, and every checkpoint must still
  ;; be exact.
  (let* ((limit 5000)
         (buffer (make-bounded-text-buffer :max-bytes 5000))
         (text (with-output-to-string (out)
                 (dotimes (index 10000)
                   (write-char (char "0123456789" (mod index 10)) out))))
         (checkpoints '(1 4096 4097 5000 5001 8193 10000)))
    (dotimes (index 10000)
      (bounded-text-buffer-append buffer (string (char text index)))
      (when (member (1+ index) checkpoints)
        (is (string= (subseq text (max 0 (- (1+ index) limit)) (1+ index))
                     (bounded-text-buffer-snapshot buffer)))
        (is (eql (and (> (1+ index) limit) t)
                 (and (bounded-text-buffer-truncated-p buffer) t)))))))

;;; ---------------------------------------------------------------------------
;;; Concurrency
;;; ---------------------------------------------------------------------------

(test concurrent-appends-and-snapshots-do-not-tear-the-buffer
  ;; One reader thread appends this session's output while a caller thread
  ;; snapshots it, so the public operations have to serialize: without the
  ;; buffer's own lock a snapshot can read a vector mid-resize and `subseq' the
  ;; half-moved region.
  (let ((buffer (make-bounded-text-buffer :max-bytes 4096))
        (failures '())
        (failures-lock (sb-thread:make-mutex :name "buffer case failures")))
    (flet ((record (condition)
             (sb-thread:with-mutex (failures-lock) (push condition failures))))
      (let ((writers (loop repeat 4
                           collect (sb-thread:make-thread
                                    (lambda ()
                                      (handler-case
                                          (loop repeat 200
                                                do (bounded-text-buffer-append
                                                    buffer "abcdefghij"))
                                        (error (condition) (record condition)))))))
            (reader (sb-thread:make-thread
                     (lambda ()
                       (handler-case
                           (loop repeat 400
                                 do (bounded-text-buffer-snapshot buffer))
                         (error (condition) (record condition)))))))
        (dolist (writer writers) (sb-thread:join-thread writer))
        (sb-thread:join-thread reader)))
    (is (null failures))
    (is (<= (utf8-length (bounded-text-buffer-snapshot buffer)) 4096))))
