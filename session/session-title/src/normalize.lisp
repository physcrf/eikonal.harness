;;;; normalize.lisp --- title text cleaning and UTF-8-safe truncation
;;;;
;;;; Port of `session-title/src/normalize.ts'.  Accepted titles are cleaned of
;;;; terminal control sequences, directional and invisible controls, and
;;;; non-whitespace C0/C1 controls; whitespace is normalized; and truncation to a
;;;; UTF-8 byte budget never splits a Unicode code point.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The control-sequence patterns embed the characters themselves
;;;;     The original spells them with `\u001B' escapes in regular-expression
;;;;     literals.  CL-PPCRE has no `\u' escape, so each pattern is built at load
;;;;     time from the literal characters the pattern names; the accepted and
;;;;     removed sets are unchanged.
;;;;   `Buffer.byteLength(input, "utf8")' is SBCL's UTF-8 encoder
;;;;     SB-EXT:STRING-TO-OCTETS with `:external-format :utf-8' is the same count,
;;;;     and it is what the rest of this port counts bytes with.
;;;;   `\s' is an explicit character set
;;;;     JavaScript's `\s' with the `u' flag includes the Unicode spaces.
;;;;     CL-PPCRE's `\s' is ASCII-only, so %NORMALIZE-WHITESPACE walks the string
;;;;     and collapses the same set the original's regular expression does.
;;;;   `.slice(0, maxWords)' is %SPLIT-SPACES
;;;;     The cleaned text holds single spaces only, so splitting on one space and
;;;;     dropping the empties is the original's `split(" ").filter(Boolean)'.

(in-package #:eikonal.harness.session.session-title)

;;; ---------------------------------------------------------------------------
;;; The patterns
;;; ---------------------------------------------------------------------------

(defparameter +escape-character+ (string (code-char #x1b))
  "One ESC, the introducer of the OSC, CSI, and two-byte escape sequences.")

(defparameter +bell-character+ (string (code-char #x07))
  "One BEL, the OSC terminator this port's patterns name.")

(defparameter +c1-osc-introducer+ (string (code-char #x9d))
  "The single-character C1 OSC introducer.")

(defparameter +c1-csi-introducer+ (string (code-char #x9b))
  "The single-character C1 CSI introducer.")

(defparameter +osc-sequence+
  (concatenate 'string
               "(?:" +escape-character+ "\\]|" +c1-osc-introducer+ ")"
               "(?:(?!" +bell-character+ "|" +escape-character+ "\\\\)[\\s\\S])*"
               "(?:" +bell-character+ "|" +escape-character+ "\\\\|$)")
  "Operating-system-command escape sequences, including unterminated tails.")

(defparameter +csi-sequence+
  (concatenate 'string
               "(?:" +escape-character+ "\\[|" +c1-csi-introducer+ ")"
               "[0-?]*[ -/]*[@-~]")
  "Control-sequence-introducer escapes such as SGR color codes.")

(defparameter +escape-sequence+
  (concatenate 'string +escape-character+ "[@-_]")
  "Remaining two-byte ESC control sequences.")

(defparameter +control-character+
  (concatenate 'string
               "["
               (coerce (append (loop for code from #x00 to #x08 collect (code-char code))
                               (list (code-char #x0b) (code-char #x0c))
                               (loop for code from #x0e to #x1f collect (code-char code))
                               (loop for code from #x7f to #x9f collect (code-char code)))
                       'string)
               "]")
  "Non-whitespace C0/C1 control characters.")

(defparameter +directional-control+
  (concatenate 'string
               "["
               (coerce (append (list (code-char #x200b)
                                     (code-char #x200e)
                                     (code-char #x200f))
                               (loop for code from #x202a to #x202e collect (code-char code))
                               (loop for code from #x2060 to #x2064 collect (code-char code))
                               (loop for code from #x2066 to #x206f collect (code-char code))
                               (list (code-char #xfeff)))
                       'string)
               "]")
  "Directional and invisible controls that can make a displayed title deceptive.")

(defparameter +whitespace-codes+
  (let ((table (make-hash-table :test #'eql)))
    (dolist (code (append (list #x09 #x0a #x0b #x0c #x0d #x20 #xa0 #x1680
                                #x2028 #x2029 #x202f #x205f #x3000 #xfeff)
                          (loop for code from #x2000 to #x200a collect code)))
      (setf (gethash code table) t))
    table)
  "The JavaScript `\s' set, which is what trimming and collapsing remove.")

;;; ---------------------------------------------------------------------------
;;; Small text helpers
;;; ---------------------------------------------------------------------------

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is an integer of one or more, naming it NAME."
  (unless (and (integerp value) (plusp value))
    (error 'session-title-error
           :message (format nil "~a must be a positive integer" name)))
  value)

(defun %utf8-byte-length (string)
  "STRING's length in UTF-8 bytes.

An unpaired surrogate has no UTF-8 encoding at all and SBCL's encoder signals on
it, while the original measures with `Buffer.byteLength', which counts one as the
three bytes of U+FFFD and never throws.  The title stream can carry a lone
surrogate — this port's JSON reader admits one — and a throw here would stop the
title cell's watermark for every later event, so the count is computed per code
point instead of by encoding the whole string."
  (let ((bytes 0))
    (loop for character across string
          for code = (char-code character)
          do (incf bytes (cond ((< code #x80) 1)
                               ((< code #x800) 2)
                               ((<= #xD800 code #xDFFF) 3)
                               ((< code #x10000) 3)
                               (t 4))))
    bytes))

(defun %whitespace-character-p (character)
  "Whether CHARACTER is in the JavaScript `\s' set."
  (and (gethash (char-code character) +whitespace-codes+) t))

(defun %clean-title-text (input)
  "Remove controls and produce one trimmed, whitespace-normalized line."
  (let ((text input))
    (dolist (pattern (list +osc-sequence+
                           +csi-sequence+
                           +escape-sequence+
                           +control-character+
                           +directional-control+))
      (setf text (cl-ppcre:regex-replace-all pattern text "")))
    (%normalize-whitespace text)))

(defun %normalize-whitespace (text)
  "Collapse every whitespace run to one space and trim both ends."
  (let ((output (make-string-output-stream))
        (pending nil)
        (seen nil))
    (loop for character across text
          do (if (%whitespace-character-p character)
                 (when seen (setf pending t))
                 (progn
                   (when pending
                     (write-char #\Space output)
                     (setf pending nil))
                   (write-char character output)
                   (setf seen t))))
    (get-output-stream-string output)))

(defun %trim-end (text)
  "TEXT without its trailing whitespace, the original's `.trimEnd()'."
  (let ((end (length text)))
    (loop while (and (plusp end)
                     (%whitespace-character-p (char text (1- end))))
          do (decf end))
    (subseq text 0 end)))

(defun %split-spaces (text)
  "TEXT's non-empty space-delimited words, in order."
  (let ((words '())
        (start 0)
        (length (length text)))
    (loop for index from 0 to length
          do (when (or (= index length) (char= (char text index) #\Space))
               (when (> index start)
                 (push (subseq text start index) words))
               (setf start (1+ index))))
    (nreverse words)))

;;; ---------------------------------------------------------------------------
;;; The public normalization
;;; ---------------------------------------------------------------------------

(defun truncate-title-utf8 (input max-bytes)
  "TEXT within MAX-BYTES encoded bytes without splitting a code point.

MAX-BYTES must be a positive integer.  Answers the longest leading code-point
prefix whose UTF-8 encoding fits the budget."
  (%assert-positive-integer "maxBytes" max-bytes)
  (if (<= (%utf8-byte-length input) max-bytes)
      input
      (let ((used 0)
            (output (make-string-output-stream)))
        (loop for character across input
              for bytes = (%utf8-byte-length (string character))
              do (when (> (+ used bytes) max-bytes)
                   (return))
                 (write-char character output)
                 (incf used bytes))
        (get-output-stream-string output))))

(defun normalize-session-title (input max-bytes)
  "One accepted title: cleaned, capped at MAX-BYTES, without a trailing space.

MAX-BYTES must be a positive integer.  The answer is terminal-safe one-line text,
possibly empty when the input was entirely control characters."
  (%trim-end (truncate-title-utf8 (%clean-title-text input) max-bytes)))

(defun fallback-session-title (input max-words max-bytes)
  "The deterministic first-prompt fallback.

The first MAX-WORDS whitespace-delimited words of the cleaned INPUT, joined by one
space and capped at MAX-BYTES encoded bytes.  Both limits must be positive
integers; the answer may be empty when the cleaned input is."
  (%assert-positive-integer "maxWords" max-words)
  (let ((words (%split-spaces (%clean-title-text input))))
    (%trim-end (truncate-title-utf8
                (format nil "~{~a~^ ~}" (subseq words 0 (min max-words (length words))))
                max-bytes))))
