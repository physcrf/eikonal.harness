;;;; sanitize.lisp --- the streaming terminal-control stripper
;;;;
;;;; Port of `terminal/terminal-bash/src/sanitize.ts'.
;;;;
;;;; The line-oriented first release: remove CSI, OSC, and short escape
;;;; sequences while carrying a split sequence across chunks, keep bash's private
;;;; prompt marker as a fact of its own, and normalize carriage returns for
;;;; line-oriented rendering.  Full terminal emulation is deliberately deferred
;;;; upstream; PROTOCOL.LISP answers the three queries that need more.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The chunk is a structure, and the printable tail is a member with a presence flag
;;;;     `SanitizedChunk' upstream is `{ text, prompt, promptTail? }', where the
;;;;     tail is present only while a marker has been seen.  The structure carries
;;;;     the same three members plus SANITIZED-CHUNK-PROMPT-TAIL-P, because a
;;;;     Common Lisp slot holding NIL cannot distinguish `no tail' from `the empty
;;;;     tail' and the original's optional member does.
;;;;   The state is slots, and the parser is one function
;;;;     `push' is a method over five private fields; here the fields are slots and
;;;;     PUSH is a function, because there is one sanitizer and no subclassing axis
;;;;     a method would buy.  The parse itself is the original's loop, one index
;;;;     over the accumulated pending text.
;;;;   Two helpers split the sequence scan out
;;;;     `%OSC-END' and `%CSI-END' answer where a control sequence ends when it has
;;;;     ended at all, which is what the loop tests before it advances.  Upstream
;;;;     computes the same two answers inline; naming them is what keeps the loop
;;;;     readable once the `break' positions become CL's `return'.

(in-package #:eikonal.harness.terminal.terminal-bash)

(alexandria:define-constant +prompt-marker-prefix+ "133;D;"
  :test #'equalp
  :documentation "The OSC marker bash emits before each controlled prompt.

Bash's own `133;D;<status>' sequence, whose content is matched by prefix.")

(alexandria:define-constant +controlled-prompt+ "dsh> "
  :test #'equalp
  :documentation "The exact printable prompt emitted after the private marker.")

(defstruct (sanitized-chunk
            (:constructor make-sanitized-chunk (text prompt prompt-tail prompt-tail-p)))
  "One sanitized chunk, plus what the chunk said about the controlled prompt.

TEXT is the printable text, PROMPT whether the private marker completed inside
this chunk, and PROMPT-TAIL the printable text after the latest marker this
chunk carries — present only when a marker has been seen and not yet flushed,
which PROMPT-TAIL-P reports."
  (text "" :read-only t :type string)
  (prompt nil :read-only t)
  (prompt-tail "" :read-only t :type string)
  (prompt-tail-p nil :read-only t))

;;; ---------------------------------------------------------------------------
;;; The sanitizer
;;; ---------------------------------------------------------------------------

(defclass sanitizer ()
  ((max-pending-bytes :initarg :max-pending-bytes :reader sanitizer-max-pending-bytes)
   (pending :initform "" :accessor %sanitizer-pending)
   (discard-mode :initform nil :accessor %sanitizer-discard-mode)
   (discard-osc-escape :initform nil :accessor %sanitizer-discard-osc-escape)
   (trailing-carriage-return :initform nil :accessor %sanitizer-trailing-cr)
   (tracking-prompt-tail :initform nil :accessor %sanitizer-tracking-prompt-tail))
  (:documentation
   "One streaming sanitizer, carrying the split-sequence state across pushes.

MAX-PENDING-BYTES bounds what an unterminated sequence may hold before the
sanitizer gives up on it and discards its own way to the terminator; see
%SANITIZER-ENFORCE-BOUND for why that is a bound and not an error."))

(defun make-sanitizer (max-pending-bytes)
  "A sanitizer that may hold MAX-PENDING-BYTES of an unterminated sequence."
  (make-instance 'sanitizer :max-pending-bytes max-pending-bytes))

;;; ---------------------------------------------------------------------------
;;; The sequence boundaries
;;; ---------------------------------------------------------------------------

(defun %osc-end (pending escape length)
  "Where the OSC sequence starting at ESCAPE in PENDING ends, and what it held.

Answers (VALUES INDEX CONTENT): INDEX is the index just past the terminator —
BEL alone, or ESC followed by a backslash — and CONTENT is the sequence's body
without it.  Answers NIL when the sequence has not terminated yet, which is what
makes the caller keep it pending."
  (declare (ignore length))
  (let ((bel (position #\Bel pending :start (+ escape 2)))
        (st (search (concatenate 'string (string #\Escape) "\\")
                    pending :start2 (+ escape 2))))
    (cond
      ((and bel st)
       (if (<= (1+ bel) (+ st 2))
           (values (1+ bel) (subseq pending (+ escape 2) bel))
           (values (+ st 2) (subseq pending (+ escape 2) st))))
      (bel (values (1+ bel) (subseq pending (+ escape 2) bel)))
      (st (values (+ st 2) (subseq pending (+ escape 2) st)))
      (t (values nil nil)))))

(defun %csi-end (pending escape length)
  "Where the CSI sequence starting at ESCAPE in PENDING ends, or NIL while open.

The end is the first final byte — 0x40 through 0x7E — after the introducer,
which is the range the original scans for."
  (loop for index from (+ escape 2) below length
        for code = (char-code (char pending index))
        when (<= #x40 code #x7e)
          return index
        finally (return nil)))

;;; ---------------------------------------------------------------------------
;;; The push
;;; ---------------------------------------------------------------------------

(defun normalize-terminal-text (text)
  "Normalize TEXT's carriage returns for line-oriented rendering.

CRLF and a standalone CR both become one newline, and BEL is removed.  A caller
that needs to know whether a CR was the last thing seen reads the sanitizer's own
trailing state instead, which is why this is a plain text transform."
  (let ((out (make-string-output-stream))
        (length (length text))
        (index 0))
    (loop while (< index length)
          do (let ((character (char text index)))
               (cond
                 ((char= character #\Return)
                  (write-char #\Newline out)
                  (when (and (< (1+ index) length)
                             (char= (char text (1+ index)) #\Newline))
                    (incf index)))
                 ((char= character (code-char 7)) nil)
                 (t (write-char character out)))
               (incf index)))
    (get-output-stream-string out)))

(defun %sanitizer-normalize-text (sanitizer text)
  "TEXT with SANITIZER's carried trailing carriage return resolved.

A CR that ended the previous chunk is prepended, so a CRLF split across two
chunks still reads as one newline; a CR that ends this one is held back instead of
being turned into a newline before whatever follows it is known."
  (let ((complete (if (%sanitizer-trailing-cr sanitizer)
                      (concatenate 'string (string #\Return) text)
                      text)))
    (setf (%sanitizer-trailing-cr sanitizer) nil)
    (when (and (plusp (length complete))
               (char= (char complete (1- (length complete))) #\Return))
      (setf complete (subseq complete 0 (1- (length complete)))
            (%sanitizer-trailing-cr sanitizer) t))
    (normalize-terminal-text complete)))

(defun %sanitizer-enforce-bound (sanitizer)
  "Give up on an unterminated sequence longer than the sanitizer may hold.

The remainder is discarded through the sequence's own terminator, which is what
keeps a pathological stream from both growing the pending text without bound and
leaking the tail of a control sequence as text."
  (let ((pending (%sanitizer-pending sanitizer)))
    (when (> (utf8-length pending) (sanitizer-max-pending-bytes sanitizer))
      (setf (%sanitizer-discard-mode sanitizer)
            (if (and (>= (length pending) 2) (char= (char pending 1) #\]))
                :osc
                :csi)
            (%sanitizer-pending sanitizer) ""))))

(defun %sanitizer-discard-prefix (sanitizer chunk)
  "CHUNK without the prefix of a sequence the sanitizer already gave up on.

Answers CHUNK unchanged when nothing is being discarded, the remainder after the
terminator when this chunk holds it, and the empty string when the terminator is
still to come."
  (let ((mode (%sanitizer-discard-mode sanitizer)))
    (cond
      ((null mode) chunk)
      ((eq mode :csi)
       (let ((end (position-if (lambda (character)
                                 (<= #x40 (char-code character) #x7e))
                               chunk)))
         (if end
             (progn (setf (%sanitizer-discard-mode sanitizer) nil)
                    (subseq chunk (1+ end)))
             "")))
      (t
       (when (%sanitizer-discard-osc-escape sanitizer)
         (setf (%sanitizer-discard-osc-escape sanitizer) nil)
         (when (and (plusp (length chunk)) (char= (char chunk 0) #\\))
           (setf (%sanitizer-discard-mode sanitizer) nil)
           (return-from %sanitizer-discard-prefix (subseq chunk 1))))
       (loop for index from 0 below (length chunk)
             for character = (char chunk index)
             do (cond
                  ((char= character #\Bel)
                   (setf (%sanitizer-discard-mode sanitizer) nil)
                   (return-from %sanitizer-discard-prefix (subseq chunk (1+ index))))
                  ((char= character #\Escape)
                   (cond
                     ((and (< (1+ index) (length chunk))
                           (char= (char chunk (1+ index)) #\\))
                      (setf (%sanitizer-discard-mode sanitizer) nil)
                      (return-from %sanitizer-discard-prefix
                        (subseq chunk (+ index 2))))
                     ((= (1+ index) (length chunk))
                      (setf (%sanitizer-discard-osc-escape sanitizer) t))))))
       ""))))

(defun sanitizer-push (sanitizer chunk)
  "Consume one decoded terminal CHUNK.

Answers a SANITIZED-CHUNK: its printable text, whether the private prompt marker
completed, and — once a marker has been seen — the printable text that followed
the latest one."
  (setf (%sanitizer-pending sanitizer)
        (concatenate 'string (%sanitizer-pending sanitizer)
                     (%sanitizer-discard-prefix sanitizer chunk)))
  (let* ((pending (%sanitizer-pending sanitizer))
         (length (length pending))
         (text (make-string-output-stream))
         (prompt-tail (make-string-output-stream))
         (prompt nil)
         (include-prompt-tail (%sanitizer-tracking-prompt-tail sanitizer))
         (index 0))
    (labels ((note-prompt ()
               (setf prompt t
                     (%sanitizer-tracking-prompt-tail sanitizer) t
                     include-prompt-tail t)
               ;; A fresh stream: the printable tail belongs to THIS marker, and
               ;; anything before it is no longer the tail of one.
               (setf prompt-tail (make-string-output-stream)))
             (append-text (value)
               (write-string value text)
               (when (%sanitizer-tracking-prompt-tail sanitizer)
                 (write-string value prompt-tail))))
      (loop while (< index length)
            do (let ((escape (position #\Escape pending :start index)))
                 (cond
                   ((null escape)
                    (append-text (subseq pending index))
                    (setf index length))
                   (t
                    (append-text (subseq pending index escape))
                    (when (>= (1+ escape) length)
                      ;; A lone trailing escape: keep it pending for the next chunk.
                      (setf index escape)
                      (return))
                    (let ((kind (char pending (1+ escape))))
                      (cond
                        ((char= kind #\])
                         (multiple-value-bind (end content)
                             (%osc-end pending escape length)
                           (unless end
                             (setf index escape)
                             (return))
                           (when (and content
                                      (<= (length +prompt-marker-prefix+)
                                          (length content))
                                      (string= +prompt-marker-prefix+ content
                                               :end1 (length +prompt-marker-prefix+)
                                               :end2 (length +prompt-marker-prefix+)))
                             (note-prompt))
                           (setf index end)))
                        ((char= kind #\[)
                         (let ((end (%csi-end pending escape length)))
                           (unless end
                             (setf index escape)
                             (return))
                           (setf index (1+ end))))
                        (t (setf index (+ escape 2))))))))))
    (setf (%sanitizer-pending sanitizer) (subseq pending index))
    (%sanitizer-enforce-bound sanitizer)
    (make-sanitized-chunk (%sanitizer-normalize-text sanitizer
                                                    (get-output-stream-string text))
                          prompt
                          (get-output-stream-string prompt-tail)
                          include-prompt-tail)))

(defun sanitizer-flush (sanitizer)
  "Flush a trailing printable fragment when the terminal ends.

Answers the remaining printable text, with any carried carriage return resolved;
an incomplete escape sequence is discarded rather than leaked as text."
  (let ((pending (%sanitizer-pending sanitizer)))
    (let ((text (if (and (plusp (length pending)) (char= (char pending 0) #\Escape))
                    ""
                    pending)))
      (setf (%sanitizer-pending sanitizer) ""
            (%sanitizer-discard-mode sanitizer) nil
            (%sanitizer-discard-osc-escape sanitizer) nil
            (%sanitizer-tracking-prompt-tail sanitizer) nil)
      (let ((normalized (%sanitizer-normalize-text sanitizer text)))
        (if (%sanitizer-trailing-cr sanitizer)
            (progn (setf (%sanitizer-trailing-cr sanitizer) nil)
                   (concatenate 'string normalized (string #\Newline)))
            normalized)))))
