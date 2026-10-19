;;;; sanitize.lisp --- the streaming terminal-control stripper's contract
;;;;
;;;; Port of the five `TerminalSanitizer' cases and the one `normalizeTerminalText'
;;;; assertion in `terminal-bash/tests/sanitize.spec.ts', plus the bounded-pending
;;;; case, which is the original's sixth.  Nothing here is dropped: the sanitizer
;;;; is pure text handling and every case it states is a case this port can state.

(in-package #:eikonal.harness.terminal.terminal-bash/tests)

(in-suite terminal-bash-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun chunk (text &optional prompt (prompt-tail "") (tail-p nil))
  "One expected sanitized chunk, spelled the way the original's literal spells one."
  (make-sanitized-chunk text prompt prompt-tail tail-p))

(defun pushed (sanitizer text)
  "The chunk TEXT produces, for comparing whole chunks the way the original does."
  (sanitizer-push sanitizer text))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test removes-split-csi-and-owned-osc-prompt-markers
  (let ((sanitizer (make-sanitizer 64)))
    (is (equalp (chunk "red") (pushed sanitizer (format nil "red~c[3" #\Escape))))
    (is (equalp (chunk (format nil " text~%"))
                (pushed sanitizer (format nil "1m text~c[0m~c~c" #\Escape #\Return #\Newline))))
    (is (equalp (chunk "")
                (pushed sanitizer (format nil "~c]133;" #\Escape))))
    (is (equalp (chunk "dsh> " t "dsh> " t)
                (pushed sanitizer (format nil "D;0~cdsh> " (code-char 7)))))))

(test drops-unrelated-osc-short-escapes-bel-and-incomplete-trailing-escape
  (let ((sanitizer (make-sanitizer 64)))
    (is (equalp (chunk "abc")
                (pushed sanitizer
                        (format nil "a~c]0;title~c\\b~c7c~c"
                                #\Escape #\Escape #\Escape (code-char 7)))))
    (is (equalp (chunk "tail") (pushed sanitizer (format nil "tail~c" #\Escape))))
    (is (string= "" (sanitizer-flush sanitizer)))
    (is (string= "" (sanitizer-flush sanitizer)))
    (is (equalp (chunk "middle")
                (pushed sanitizer (format nil "~c]0;one~cmiddle~c\\"
                                          #\Escape (code-char 7) #\Escape))))
    (is (equalp (chunk "middle")
                (pushed sanitizer (format nil "~c]0;one~c\\middle~c"
                                          #\Escape #\Escape (code-char 7)))))
    (is (equalp (chunk "")
                (pushed sanitizer (format nil "~c]0;title~c\\" #\Escape #\Escape))))))

(test normalizes-crlf-and-standalone-carriage-returns
  (is (string= (format nil "a~%b~%c")
               (normalize-terminal-text
                (format nil "a~c~cb~cc~c" #\Return #\Newline #\Return (code-char 7))))))

(test carries-a-trailing-carriage-return-across-chunks
  (let ((sanitizer (make-sanitizer 64)))
    (is (equalp (chunk "a") (pushed sanitizer (format nil "a~c" #\Return))))
    (is (equalp (chunk (format nil "~%b"))
                (pushed sanitizer (format nil "~cb" #\Newline))))
    (is (equalp (chunk "") (pushed sanitizer (format nil "~c" #\Return))))
    (is (string= (string #\Newline) (sanitizer-flush sanitizer)))))

(test reports-printable-prompt-text-that-follows-a-marker-in-a-later-chunk
  (let ((sanitizer (make-sanitizer 64)))
    (is (equalp (chunk "" t "" t)
                (pushed sanitizer (format nil "~c]133;D;0~c" #\Escape (code-char 7)))))
    (is (equalp (chunk "dsh> " nil "dsh> " t) (pushed sanitizer "dsh> ")))))

(test bounds-and-discards-unterminated-control-sequences-through-their-terminators
  ;; A 16-character body under an 8-byte bound: every case below gives up on the
  ;; sequence and then has to find its own terminator before text resumes.
  (let ((init (format nil "~c]0;~a" #\Escape (make-string 16 :initial-element #\x))))
    (let ((osc-bel (make-sanitizer 8)))
      (is (equalp (chunk "") (pushed osc-bel init)))
      (is (equalp (chunk "tail")
                  (pushed osc-bel (format nil "more~ctail" (code-char 7))))))

    (let ((osc-st (make-sanitizer 8)))
      (pushed osc-st init)
      (is (equalp (chunk "") (pushed osc-st (format nil "more~c" #\Escape))))
      (is (equalp (chunk "tail") (pushed osc-st "\\tail"))))

    (let ((osc-direct-st (make-sanitizer 8)))
      (pushed osc-direct-st init)
      (is (equalp (chunk "tail")
                  (pushed osc-direct-st (format nil "more~c\\tail" #\Escape)))))

    (let ((osc-false-st (make-sanitizer 8)))
      (pushed osc-false-st init)
      (pushed osc-false-st (string #\Escape))
      (is (equalp (chunk "") (pushed osc-false-st "more")))
      (is (equalp (chunk "tail")
                  (pushed osc-false-st (format nil "~ctail" (code-char 7))))))

    (let ((osc-non-terminating (make-sanitizer 8)))
      (pushed osc-non-terminating init)
      (is (equalp (chunk "tail")
                  (pushed osc-non-terminating
                          (format nil "more~cxmore~ctail" #\Escape (code-char 7))))))

    (let ((csi (make-sanitizer 8)))
      (is (equalp (chunk "")
                  (pushed csi (format nil "~c[~a" #\Escape (make-string 16 :initial-element #\1)))))
      (is (equalp (chunk "") (pushed csi "123")))
      (is (equalp (chunk "text") (pushed csi "mtext"))))

    (let ((flushed (make-sanitizer 8)))
      (pushed flushed init)
      (is (string= "" (sanitizer-flush flushed)))
      (is (equalp (chunk "text") (pushed flushed "text"))))))
