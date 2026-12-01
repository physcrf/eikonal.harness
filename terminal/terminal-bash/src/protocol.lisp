;;;; protocol.lisp --- the narrow terminal-protocol responder
;;;;
;;;; The original builds `@xterm/headless' — a full terminal emulator — and uses
;;;; it for exactly one thing: `terminal.onData(…)` is subscribed, so whatever the
;;;; emulator decides to *reply* to the shell is written back to the PTY.  An
;;;; interactive bash asks three questions through that channel:
;;;;
;;;;   ESC [ 6 n        where is the cursor?          → ESC [ row ; col R
;;;;   ESC [ 5 n        are you there?                → ESC [ 0 n
;;;;   ESC [ c          what terminal are you?        → ESC [ ? 1 ; 2 c
;;;;
;;;; This file answers those three and tracks a line-oriented cursor to answer the
;;;; first.  It is not an emulator and does not claim to be: it does not scroll, it
;;;; does not keep a screen, it ignores every cursor-motion sequence, and it
;;;; answers a query only while the reply can still be correct for the position
;;;; it tracks.  LOG.MD's §六 records the narrowing.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The emulator is replaced, not ported
;;;;     See above.  `@xterm/headless' is a browser-quality terminal; nothing in
;;;;     this checkout needs one, and the goal's scope records the replacement.
;;;;   The parser carries split sequences itself
;;;;     `emulator.write(data)' is fed whatever arrives and buffers internally; an
;;;;     incomplete sequence at the end of a chunk is held in PENDING here and
;;;;     rejoined to the next push, which is the same behaviour with the state in
;;;;     one visible place.
;;;;   A reply is a value, not a write
;;;;     `onData' hands the response to a callback the session subscribes with; the
;;;;     push answers the responses in order instead, and the session writes them.
;;;;     A push with no query in it therefore costs no I/O at all.
;;;;   The cursor moves forward only on printable text
;;;;     The emulator recomputes the cursor from the whole screen; this one counts
;;;;     printable characters and resets on CR/LF, which is exact for the
;;;;     line-oriented output a controlled prompt produces and approximate for a
;;;;     full-screen application.  A `ESC [ … H' or `ESC [ 2 J' is ignored rather
;;;;     than obeyed, so a full-screen program's cursor query would be answered
;;;;     from the last line-oriented position.

(in-package #:eikonal.harness.terminal.terminal-bash)

(alexandria:define-constant +response-primary-device-attributes+ "?1;2c"
  :test #'equalp
  :documentation "What this port answers to a primary device-attributes request.

`?1;2' is the original's own emulator identity — a VT100 with advanced video —
and is what an interactive shell is asking for when it probes the terminal.")

(defclass protocol-responder ()
  ((cols :initarg :cols :initform 80 :reader protocol-responder-cols)
   (rows :initarg :rows :initform 24 :reader protocol-responder-rows)
   (row :initform 1 :accessor protocol-responder-row)
   (col :initform 1 :accessor protocol-responder-col)
   (state :initform :ground :accessor %responder-state)
   (pending :initform "" :accessor %responder-pending)
   (sequence-start :initform 0 :accessor %responder-sequence-start)
   (params :initform "" :accessor %responder-params))
  (:documentation
   "The three answers an interactive shell needs, and the cursor they need.

ROW and COL are one-based and follow the printable text seen so far, which is
what the cursor-position report carries.  COLS and ROWS are the geometry the
session was spawned with; they are informational, because the reply this port
sends is the tracked position and not a clamped one."))

(defun make-protocol-responder (&key cols rows)
  "A responder for a terminal COLS wide and ROWS tall."
  (make-instance 'protocol-responder :cols cols :rows rows))

(defun %responder-reply (responder final params)
  "The reply FINAL and PARAMS call for, or NIL for a sequence with none.

`ESC [ 6 n' is the cursor-position report, `ESC [ 5 n' the plain device-status
report, and `ESC [ c' — with or without an explicit `0' — the primary
device-attributes request.  Every other final byte is a sequence this port
consumes and answers nothing to."
  (cond
    ((and (char= final #\n) (string= params "6"))
     (format nil "~c[~d;~dR" #\Escape
             (protocol-responder-row responder)
             (protocol-responder-col responder)))
    ((and (char= final #\n) (string= params "5"))
     (format nil "~c[0n" #\Escape))
    ((and (char= final #\c) (or (string= params "") (string= params "0")))
     (format nil "~c[~a" #\Escape +response-primary-device-attributes+))
    (t nil)))

(defun protocol-responder-push (responder data)
  "Consume one decoded chunk of terminal output.

Answers the list of replies the chunk calls for, in the order the queries
appeared.  A query split across two chunks is answered by the push that completes
it."
  (let* ((text (concatenate 'string (%responder-pending responder) data))
         (responses '())
         (length (length text))
         (index 0))
    ;; The carry always begins at its introducer, so the machine restarts in the
    ;; ground state: the escape at the front is what re-drives it.  Resuming in
    ;; the state the last push left would read that introducer as the sequence's
    ;; own content.
    (setf (%responder-pending responder) ""
          (%responder-state responder) :ground)
    (loop while (< index length)
          do (let ((character (char text index))
                   (state (%responder-state responder)))
               (cond
                 ((eq state :ground)
                  (cond
                    ((char= character #\Escape)
                     (setf (%responder-state responder) :escape
                           (%responder-sequence-start responder) index
                           (%responder-params responder) "")
                     (incf index))
                    ((char= character #\Newline)
                     (incf (protocol-responder-row responder))
                     (setf (protocol-responder-col responder) 1)
                     (incf index))
                    ((char= character #\Return)
                     (setf (protocol-responder-col responder) 1)
                     (incf index))
                    ((char= character #\Backspace)
                     (setf (protocol-responder-col responder)
                           (max 1 (1- (protocol-responder-col responder))))
                     (incf index))
                    ((or (< (char-code character) 32)
                         (= (char-code character) 127))
                     ;; Every other control character occupies no cell.
                     (incf index))
                    (t
                     (incf (protocol-responder-col responder))
                     (incf index))))
                 ((eq state :escape)
                  (cond
                    ((char= character #\[)
                     (setf (%responder-state responder) :csi
                           (%responder-params responder) "")
                     (incf index))
                    ((char= character #\])
                     (setf (%responder-state responder) :osc)
                     (incf index))
                    (t
                     ;; A two-byte escape (save/restore cursor and friends).
                     (setf (%responder-state responder) :ground)
                     (incf index))))
                 ((eq state :csi)
                  (if (<= #x40 (char-code character) #x7e)
                      (let ((reply (%responder-reply responder character
                                                     (%responder-params responder))))
                        (setf (%responder-state responder) :ground)
                        (incf index)
                        ;; A fresh string per reply, so pushing here is what the
                        ;; caller receives; the helper cannot push for it.
                        (when reply (push reply responses)))
                      (progn
                        (setf (%responder-params responder)
                              (concatenate 'string
                                           (%responder-params responder)
                                           (string character)))
                        (incf index))))
                 ((eq state :osc)
                  (cond
                    ((char= character #\Bel)
                     (setf (%responder-state responder) :ground)
                     (incf index))
                    ((char= character #\Escape)
                     (setf (%responder-state responder) :osc-escape)
                     (incf index))
                    (t (incf index))))
                 ((eq state :osc-escape)
                  ;; A backslash terminates the string; anything else means the
                  ;; escape was string content and the string continues.
                  (setf (%responder-state responder)
                        (if (char= character #\\) :ground :osc))
                  (incf index)))))
    (unless (eq (%responder-state responder) :ground)
      (setf (%responder-pending responder)
            (subseq text (%responder-sequence-start responder))))
    (nreverse responses)))
