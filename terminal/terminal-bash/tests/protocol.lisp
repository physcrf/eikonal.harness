;;;; protocol.lisp --- the narrow terminal-protocol responder's contract
;;;;
;;;; The original has no spec for this behaviour of its own: `@xterm/headless'
;;;; answers these queries as a side effect of being a terminal emulator, and the
;;;; session spec asserts only that the reply reached the terminal.  This file
;;;; states the three answers and the cursor they are computed from, which is what
;;;; the replacement owes.

(in-package #:eikonal.harness.terminal.terminal-bash/tests)

(in-suite terminal-bash-suite)

(defun reply (responder text)
  "The replies TEXT produces, as a list of strings."
  (protocol-responder-push responder text))

(defun cursor-position-report (row col)
  "A cursor-position report for ROW and COL."
  (format nil "~c[~d;~dR" #\Escape row col))

(test answers-a-cursor-position-query-from-the-tracked-position
  (let ((responder (make-protocol-responder :cols 80 :rows 24)))
    ;; Five printable characters put the cursor in column six, still on row one.
    (is (equal (list (cursor-position-report 1 6))
               (reply responder (format nil "dsh> ~c[6n" #\Escape))))
    (is (= 1 (protocol-responder-row responder)))
    (is (= 6 (protocol-responder-col responder)))))

(test answers-a-query-split-across-two-chunks
  (let ((responder (make-protocol-responder)))
    (is (equal '() (reply responder (format nil "dsh> ~c[" #\Escape))))
    (is (equal (list (cursor-position-report 1 6))
               (reply responder "6n")))))

(test answers-device-attributes-and-device-status-queries
  (let ((responder (make-protocol-responder)))
    (is (equal (list (format nil "~c[?1;2c" #\Escape))
               (reply responder (format nil "~c[c" #\Escape))))
    (is (equal (list (format nil "~c[?1;2c" #\Escape))
               (reply responder (format nil "~c[0c" #\Escape))))
    (is (equal (list (format nil "~c[0n" #\Escape))
               (reply responder (format nil "~c[5n" #\Escape))))))

(test consumes-sequences-a-terminal-answers-nothing-to
  (let ((responder (make-protocol-responder)))
    ;; A CSI sequence, an OSC sequence terminated by BEL, a two-byte escape, and
    ;; then a query: only the query is answered, and the text around them is
    ;; counted for the cursor it leaves.
    (is (equal '()
               (reply responder
                      (format nil "ab~c[1;2Hcd~c]0;title~cef~c7gh"
                              #\Escape #\Escape (code-char 7) #\Escape))))
    (is (equal (list (cursor-position-report 1 9))
               (reply responder (format nil "~c[6n" #\Escape))))))

(test tracks-carriage-returns-newlines-and-multibyte-characters
  (let ((responder (make-protocol-responder)))
    ;; "ab" then CR returns to column one, "cd" advances to three, LF moves to row
    ;; two column one, and two astral characters advance to column three.
    (is (equal '() (reply responder (format nil "ab~ccd~%😀😀" #\Return))))
    (is (= 2 (protocol-responder-row responder)))
    (is (= 3 (protocol-responder-col responder)))
    (is (equal (list (cursor-position-report 2 3))
               (reply responder (format nil "~c[6n" #\Escape))))))

(test keeps-an-incomplete-sequence-for-the-next-chunk
  (let ((responder (make-protocol-responder)))
    ;; An unterminated OSC carries over; the terminator arrives next and the text
    ;; after it counts from where the text before it left off.
    (is (equal '() (reply responder (format nil "ab~c]0;ti" #\Escape))))
    (is (equal (list (cursor-position-report 1 5))
               (reply responder (format nil "tle~ccd~c[6n" (code-char 7) #\Escape))))))
