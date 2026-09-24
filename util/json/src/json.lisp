;;;; json.lisp --- JSON reading and writing over the harness value model
;;;;
;;;; There is no upstream file to port.  `JSON.parse` and `JSON.stringify` are
;;;; part of the JavaScript runtime, and every package that speaks a provider
;;;; wire protocol calls them: an SSE payload is parsed, a request body is
;;;; written, and a durable index file is both.  DSH.UTIL.VALUES decides whether
;;;; a value survives a JSON round trip and hands back a detached copy, but it
;;;; deliberately has no writer, so the text had no producer and no consumer.
;;;;
;;;; The model here is that same one, and this file is written to agree with it
;;;; value for value:
;;;;
;;;;   object   a plist whose keys are strings or symbols
;;;;   array    a general vector
;;;;   null     NIL
;;;;   true     T
;;;;   string   a string
;;;;   number   an integer, or a finite float
;;;;
;;;; Two values the model could not already spell are named here, and both for
;;;; the same reason, that a document read here is written back out.
;;;;
;;;; JSON `false` is :FALSE.  JavaScript tells `false` from `null`, and so must a
;;;; port that round-trips a provider's tool input: a model that sends
;;;; `{"x": false}` must not have its durable argument string rewritten to
;;;; `{"x": null}`.
;;;;
;;;; The empty JSON object is +EMPTY-OBJECT+.  An object is a plist and the
;;;; empty plist is NIL, which is what null is spelled with — the one leak
;;;; DSH.UTIL.VALUES' own header names.  A model that calls a tool with no
;;;; arguments sends `{}`, and writing that as `null` would hand the provider a
;;;; different request.
;;;;
;;;; Both are keywords, the one marker DSH.UTIL.VALUES admits as a JSON value,
;;;; so both survive a snapshot and neither needs that package changed.
;;;; Everything else is unchanged: every other keyword denotes the string its
;;;; name spells.
;;;;
;;;; Three differences from the original's runtime, each a place where the
;;;; platform's behaviour does not migrate:
;;;;
;;;;   A float prints with its own float format
;;;;     `JSON.stringify` has one number type.  CL prints a double float as
;;;;     `1.0d0` unless *READ-DEFAULT-FLOAT-FORMAT* says otherwise, and `1.0d0`
;;;;     is not JSON, so floats are printed with that variable bound to
;;;;     DOUBLE-FLOAT.  The digits are then the shortest that read back to the
;;;;     same float, which is what the original prints too, but an integral
;;;;     float still prints as `1.0` where the original writes `1`.  Both denote
;;;;     the same number, so a provider reads them the same.
;;;;
;;;;   A keyword is spelled by its downcased name
;;;;     `(symbol-name :user_data)` is "USER_DATA", and the wire spells that
;;;;     field `user_data`.  A symbol is downcased so that a keyword can be used
;;;;     where the original uses a string.  Wire objects in this port name their
;;;;     keys with strings rather than keywords anyway, so the rule is a
;;;;     convenience rather than a mechanism anything depends on.
;;;;
;;;;   A number outside the double-float range is refused
;;;;     `JSON.parse("1e400")` answers Infinity, which `JSON.stringify` then
;;;;     writes back as `null`.  DSH.UTIL.VALUES refuses an infinity, so a value
;;;;     read here has to be one it admits, and an out-of-range literal is a
;;;;     JSON-ERROR instead.  A lone surrogate is refused on the way in for the
;;;;     same kind of reason, not for want of a character to hold it — SBCL's
;;;;     CHARACTER is wide enough — but because a lone surrogate is not encodable
;;;;     text, so a document carrying one has no reading here.  The writer meets
;;;;     the mirror of that: it escapes one as `\uXXXX', which is ES2019
;;;;     well-formed stringification and what `JSON.stringify' does.
;;;;
;;;; Two behaviours are copied rather than chosen.  A duplicate object key keeps
;;;; the last value, as `JSON.parse` does, so an entry is replaced in place
;;;; rather than appended.  A control character below U+0020 must be escaped
;;;; inside a string, which is the one place the original's parser is stricter
;;;; than its own writer.

(in-package #:dsh.util.json)

;;; ---------------------------------------------------------------------------
;;; Failure
;;; ---------------------------------------------------------------------------

(define-condition json-error (error)
  ((message :initarg :message :reader json-error-message)
   (position :initarg :position :initform nil :reader json-error-position))
  (:documentation
   "A document this reader cannot read, or a value this writer cannot write.

POSITION is the character offset the reader reached, or NIL for a writer
failure, which has no input to point into.")
  (:report (lambda (condition stream)
             (let ((position (json-error-position condition)))
               (if position
                   (format stream "~a (at character ~d)"
                           (json-error-message condition) position)
                   (format stream "~a" (json-error-message condition)))))))

;;; ---------------------------------------------------------------------------
;;; What a JSON value is here
;;; ---------------------------------------------------------------------------
;;; These are the same judgements DSH.UTIL.VALUES makes, kept in step with it by
;;; the round-trip cases in the test suite rather than by a shared call: the
;;; writer would otherwise walk every value twice.

(defconstant +empty-object+ :empty-object
  "The empty JSON object, which the plist model cannot otherwise spell.

An object is a plist and the empty plist is NIL, and NIL is what null is
spelled with — the one leak DSH.UTIL.VALUES' own header names.  A provider
payload is read and written back, so the two cannot be the same value here: a
model that calls a tool with no arguments sends `{}`, and writing that as `null`
would hand the provider a different request.  The empty object is therefore a
keyword of its own, spelled `{}` and read from `{}`.

A keyword is the only marker DSH.UTIL.VALUES admits as a JSON value, so this
one is visible to it and survives a snapshot.  It is the second keyword with a
literal spelling rather than a name spelling; :FALSE is the first, for the same
reason, that the model had no room for a value JSON has.")

(defun %json-number-p (value)
  "Whether VALUE is a number JSON carries without loss.

An integer qualifies, as does a finite float.  A ratio and a complex have no
JSON spelling, and an infinity or a NaN is what `JSON.stringify` writes as null,
which DSH.UTIL.VALUES refuses outright."
  (cond ((integerp value) t)
        ((floatp value) (not (or (sb-ext:float-infinity-p value)
                                 (sb-ext:float-nan-p value))))
        (t nil)))

(defun %json-array-p (value)
  "Whether VALUE is a vector a JSON array is spelled with.

Only a general vector qualifies.  A vector with a declared element type is how
binary data is spelled in this port, and the original refuses that too: a typed
array is not an Array."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %json-key-p (key)
  "Whether KEY spells an object entry here.

The original accepts string keys only, because a JavaScript object can also
carry symbol keys that JSON would drop.  A plist key is a symbol or a string and
both are visible, so both are accepted."
  (or (symbolp key) (stringp key)))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defconstant +max-depth+ 512
  "How deep a document may nest before this reader gives up.

`JSON.parse` recurses on the platform stack and answers a RangeError when it
runs out.  The counterpart here is a clean JSON-ERROR rather than a Lisp stack
exhaustion, which is not recoverable in every SBCL build.  Provider payloads nest
a handful of levels, so the bound is never reached by a real document.")

(defstruct (%reader (:constructor %make-reader (text)))
  (text "" :type string)
  (position 0 :type fixnum)
  (depth 0 :type fixnum))

(defun %fail (reader message)
  "Signal a JSON-ERROR naming MESSAGE at READER's position."
  (error 'json-error :message message :position (%reader-position reader)))

(defun %character (reader)
  "The character READER stands on, or NIL at the end of the document."
  (let ((position (%reader-position reader)))
    (if (>= position (length (%reader-text reader)))
        nil
        (char (%reader-text reader) position))))

(defun %advance (reader)
  "Move READER past one character."
  (incf (%reader-position reader))
  nil)

(defun %at-end-p (reader)
  "Whether READER has consumed the whole document."
  (>= (%reader-position reader) (length (%reader-text reader))))

(defun %json-whitespace-p (character)
  "Whether CHARACTER is one of the four characters JSON calls whitespace.

The set is exactly space, tab, line feed, and carriage return.  It is narrower
than the set `String.prototype.trim` strips, which is why the original's own
parser cannot reuse its trim."
  (or (char= character #\Space)
      (char= character #\Tab)
      (char= character #\Newline)
      (char= character #\Return)))

(defun %skip-whitespace (reader)
  "Move READER past the whitespace it stands on."
  (loop while (let ((character (%character reader)))
                (and character (%json-whitespace-p character)))
        do (%advance reader))
  nil)

(defun %expect-literal (reader literal)
  "Consume LITERAL from READER, or fail.

Every literal is ASCII, so comparing character counts is comparing bytes."
  (let ((start (%reader-position reader))
        (end (+ (%reader-position reader) (length literal))))
    (unless (and (<= end (length (%reader-text reader)))
                 (string= (%reader-text reader) literal :start1 start :end1 end))
      (%fail reader (format nil "expected ~a" literal)))
    (incf (%reader-position reader) (length literal))
    nil))

(defun %read-hex4 (reader)
  "The value of the four hexadecimal digits READER stands on."
  (let ((end (+ (%reader-position reader) 4)))
    (when (> end (length (%reader-text reader)))
      (%fail reader "a truncated \\u escape"))
    (let ((value 0))
      (loop for position from (%reader-position reader) below end
            for digit = (digit-char-p (char (%reader-text reader) position) 16)
            do (unless digit
                 (%fail reader "a \\u escape needs four hexadecimal digits"))
               (setf value (+ (* value 16) digit)))
      (incf (%reader-position reader) 4)
      value)))

(defun %read-unicode-escape (reader)
  "The character one \\uXXXX escape denotes, joining a surrogate pair.

The original answers a JavaScript string, which may hold a lone surrogate.
SBCL's CHARACTER is a Unicode scalar value and cannot, so a lone surrogate is a
malformed document here rather than a value."
  (let ((code (%read-hex4 reader)))
    (cond ((< code #xd800) (code-char code))
          ((<= code #xdbff)
           (unless (and (<= (+ (%reader-position reader) 2) (length (%reader-text reader)))
                        (char= (char (%reader-text reader) (%reader-position reader)) #\\)
                        (char= (char (%reader-text reader) (1+ (%reader-position reader))) #\u))
             (%fail reader "a high surrogate not followed by a low one"))
           (incf (%reader-position reader) 2)
           (let ((low (%read-hex4 reader)))
             (unless (<= #xdc00 low #xdfff)
               (%fail reader "a high surrogate not followed by a low one"))
             (code-char (+ #x10000
                           (* (- code #xd800) #x400)
                           (- low #xdc00)))))
          ((<= code #xdfff) (%fail reader "a lone low surrogate"))
          (t (code-char code)))))

(defun %read-string (reader)
  "The string READER stands on, which must start at an opening quote."
  (%advance reader)
  (with-output-to-string (out)
    (loop
      (let ((character (%character reader)))
        (cond ((null character) (%fail reader "an unterminated string"))
              ((char= character #\")
               (%advance reader)
               (return))
              ((char= character #\\)
               (%advance reader)
               (let ((escape (%character reader)))
                 (unless escape (%fail reader "an unterminated escape"))
                 (%advance reader)
                 (case escape
                   (#\" (write-char #\" out))
                   (#\\ (write-char #\\ out))
                   (#\/ (write-char #\/ out))
                   (#\b (write-char #\Backspace out))
                   (#\f (write-char #\Page out))
                   (#\n (write-char #\Newline out))
                   (#\r (write-char #\Return out))
                   (#\t (write-char #\Tab out))
                   (#\u (write-char (%read-unicode-escape reader) out))
                   (t (%fail reader (format nil "unknown escape \\~a" escape))))))
              ((< (char-code character) #x20)
               (%fail reader "a raw control character in a string"))
              (t (%advance reader)
                 (write-char character out)))))))

(defun %read-float (reader token)
  "TOKEN read as a double float, or a failure when it is out of range."
  (handler-case
      (let ((*read-default-float-format* 'double-float))
        (read-from-string token))
    (error ()
      (%fail reader (format nil "the number ~a is out of range" token)))))

(defun %read-number (reader)
  "The number READER stands on, which must start at a digit or a minus sign."
  (let* ((text (%reader-text reader))
         (start (%reader-position reader))
         (fraction-p nil))
    (when (char= (char text (%reader-position reader)) #\-)
      (%advance reader))
    (let ((digits (%reader-position reader)))
      (cond ((and (not (%at-end-p reader)) (char= (char text (%reader-position reader)) #\0))
             (%advance reader))
            (t (loop while (let ((character (%character reader)))
                             (and character (digit-char-p character)))
                     do (%advance reader))))
      (when (= digits (%reader-position reader))
        (%fail reader "a number needs an integer part")))
    (when (let ((character (%character reader)))
            (and character (char= character #\.)))
      (setf fraction-p t)
      (%advance reader)
      (let ((digits (%reader-position reader)))
        (loop while (let ((character (%character reader)))
                      (and character (digit-char-p character)))
              do (%advance reader))
        (when (= digits (%reader-position reader))
          (%fail reader "a fraction needs a digit"))))
    (when (let ((character (%character reader)))
            (and character (or (char= character #\e) (char= character #\E))))
      (setf fraction-p t)
      (%advance reader)
      (when (let ((character (%character reader)))
              (and character (or (char= character #\+) (char= character #\-))))
        (%advance reader))
      (let ((digits (%reader-position reader)))
        (loop while (let ((character (%character reader)))
                      (and character (digit-char-p character)))
              do (%advance reader))
        (when (= digits (%reader-position reader))
          (%fail reader "an exponent needs a digit"))))
    (let ((token (subseq text start (%reader-position reader))))
      (if fraction-p (%read-float reader token) (parse-integer token)))))

(defun %read-array (reader)
  "The array READER stands on, which must start at an opening bracket."
  (%advance reader)
  (%skip-whitespace reader)
  (if (let ((character (%character reader)))
        (and character (char= character #\])))
      (progn (%advance reader) #())
      (let ((items '()))
        (loop
          (push (%read-value reader) items)
          (%skip-whitespace reader)
          (let ((character (%character reader)))
            (cond ((null character) (%fail reader "an unterminated array"))
                  ((char= character #\,)
                   (%advance reader)
                   (%skip-whitespace reader))
                  ((char= character #\])
                   (%advance reader)
                   (return))
                  (t (%fail reader "expected , or ] in an array")))))
        (coerce (nreverse items) 'vector))))

(defun %read-object (reader)
  "The object READER stands on, which must start at an opening brace.

A repeated key replaces the entry it repeats, which is what `JSON.parse` answers:
the last value wins and the key keeps its first position."
  (%advance reader)
  (%skip-whitespace reader)
  (if (let ((character (%character reader)))
        (and character (char= character #\})))
      (progn (%advance reader) +empty-object+)
      (let ((pairs '()))
        (loop
          (unless (let ((character (%character reader)))
                    (and character (char= character #\")))
            (%fail reader "an object key must be a string"))
          (let ((key (%read-string reader)))
            (%skip-whitespace reader)
            (unless (let ((character (%character reader)))
                      (and character (char= character #\:)))
              (%fail reader "expected : after an object key"))
            (%advance reader)
            (%skip-whitespace reader)
            (let ((value (%read-value reader))
                  (entry (assoc key pairs :test #'equal)))
              (if entry
                  (setf (cdr entry) value)
                  (setf pairs (nconc pairs (list (cons key value)))))))
          (%skip-whitespace reader)
          (let ((character (%character reader)))
            (cond ((null character) (%fail reader "an unterminated object"))
                  ((char= character #\,)
                   (%advance reader)
                   (%skip-whitespace reader))
                  ((char= character #\})
                   (%advance reader)
                   (return))
                  (t (%fail reader "expected , or } in an object")))))
        (loop for (key . value) in pairs append (list key value)))))

(defun %read-value (reader)
  "The value READER stands on, consuming it."
  (when (>= (%reader-depth reader) +max-depth+)
    (%fail reader "the document nests too deeply"))
  (let ((character (%character reader)))
    (cond ((null character) (%fail reader "unexpected end of input"))
          ((char= character #\{)
           (incf (%reader-depth reader))
           (unwind-protect (%read-object reader)
             (decf (%reader-depth reader))))
          ((char= character #\[)
           (incf (%reader-depth reader))
           (unwind-protect (%read-array reader)
             (decf (%reader-depth reader))))
          ((char= character #\") (%read-string reader))
          ((char= character #\t) (%expect-literal reader "true") t)
          ((char= character #\f) (%expect-literal reader "false") :false)
          ((char= character #\n) (%expect-literal reader "null") nil)
          ((or (char= character #\-) (digit-char-p character))
           (%read-number reader))
          (t (%fail reader (format nil "unexpected character ~s" character))))))

(defun json-parse (text)
  "The value TEXT denotes, or a JSON-ERROR naming where it stopped making sense.

TEXT is a string, not bytes: decoding is the transport's business, so this
function never has to decide what to do with a malformed UTF-8 sequence.

Objects read as plists keyed by strings, arrays as general vectors, null as NIL,
true as T, and false as :FALSE.  Trailing input after the value is a failure,
which is what `JSON.parse` does."
  (let ((reader (%make-reader text)))
    (%skip-whitespace reader)
    (let ((value (%read-value reader)))
      (%skip-whitespace reader)
      (unless (%at-end-p reader)
        (%fail reader "unexpected trailing input"))
      value)))

;;; ---------------------------------------------------------------------------
;;; Writing
;;; ---------------------------------------------------------------------------

(defun %symbol-spelling (symbol)
  "SYMBOL's name as this writer spells it: downcased.

A symbol's own name is upcased by the reader, and the wire spells a field in
lower case, so a keyword used where the original uses a string has to be
downcased to come out right."
  (string-downcase (symbol-name symbol)))

(defun %write-string (value out)
  "VALUE as a JSON string literal.

The escape set is `JSON.stringify`'s: the two mandatory escapes, the five short
control escapes, and \\uXXXX for the rest of C0 and for an unpaired surrogate —
the ES2019 well-formed-stringification rule.  Every other character is written as
itself, which is what the original does — JSON permits raw non-ASCII, and so does
the UTF-8 this port writes.  A lone surrogate is the one non-ASCII code point
that rule escapes, because it is not encodable text at all.

A well-formed pair is one astral character here, so every code point in the
surrogate block is unpaired by construction; SBCL's CHARACTER is wide enough to
hold one, which is why the writer can meet one at all."
  (write-char #\" out)
  (loop for character across value
        do (case character
             (#\" (write-string "\\\"" out))
             (#\\ (write-string "\\\\" out))
             (#\Backspace (write-string "\\b" out))
             (#\Page (write-string "\\f" out))
             (#\Newline (write-string "\\n" out))
             (#\Return (write-string "\\r" out))
             (#\Tab (write-string "\\t" out))
             (t (let ((code (char-code character)))
                  (if (or (< code #x20)
                          (<= #xD800 code #xDFFF))
                      ;; Lowercase, as `JSON.stringify' writes these.
                      (write-string (string-downcase (format nil "\\u~v,'0x" 4 code)) out)
                      (write-char character out))))))
  (write-char #\" out))

(defun %write-float (value out)
  "VALUE as a JSON number.

The float format is bound to VALUE's own type, because a float prints with an
exponent marker unless the default format is its format: a double float would
otherwise come out as `1.0d0` and a single float as `1.0f0`, and neither is JSON.
The digits are then the shortest that read back to the same float, which is what
the original prints too.  An infinity or a NaN is refused, because
`JSON.stringify` writes null for both and DSH.UTIL.VALUES refuses them."
  (unless (%json-number-p value)
    (error 'json-error :message (format nil "~s has no JSON spelling" value)))
  (let ((*read-default-float-format*
          (if (typep value 'double-float) 'double-float 'single-float)))
    (write-string (princ-to-string value) out)))

(defun %write-array (value out)
  "VALUE as a JSON array."
  (write-char #\[ out)
  (loop for index from 0 below (length value)
        do (when (plusp index) (write-char #\, out))
           (%write-json (aref value index) out))
  (write-char #\] out))

(defun %write-object (value out)
  "VALUE as a JSON object.

Entry order is the plist's, and an odd trailing element is written as an entry
holding null, which is how DSH.UTIL.VALUES reads such a plist too."
  (write-char #\{ out)
  (loop for (key item) on value by #'cddr
        for first = t then nil
        do (unless first (write-char #\, out))
           (cond ((stringp key) (%write-string key out))
                 ((symbolp key) (%write-string (%symbol-spelling key) out))
                 (t (error 'json-error
                           :message (format nil "~s cannot be an object key" key))))
           (write-char #\: out)
           (%write-json item out))
  (write-char #\} out))

(defun %write-json (value out)
  "Write VALUE to OUT as JSON, or fail when it has no JSON spelling."
  (cond ((null value) (write-string "null" out))
        ((eq value t) (write-string "true" out))
        ((eq value :false) (write-string "false" out))
        ((eq value +empty-object+) (write-string "{}" out))
        ((keywordp value) (%write-string (%symbol-spelling value) out))
        ((stringp value) (%write-string value out))
        ((integerp value) (format out "~d" value))
        ((floatp value) (%write-float value out))
        ((%json-array-p value) (%write-array value out))
        ((consp value) (%write-object value out))
        (t (error 'json-error :message (format nil "~s has no JSON spelling" value))))
  nil)

(defun json-stringify (value)
  "VALUE written as JSON, or a JSON-ERROR when it has no JSON spelling.

NIL is null, T is true, :FALSE is false, another keyword is the string its name
spells, and a symbol key is that name too.  An object is a plist, an array a
general vector, and anything else with no JSON spelling — a ratio, a complex, an
infinity, a NaN, a symbol that is not a keyword — is refused rather than written
as the null `JSON.stringify` would produce."
  (with-output-to-string (out)
    (%write-json value out)))

;;; ---------------------------------------------------------------------------
;;; Reading a wire object
;;; ---------------------------------------------------------------------------

(defun json-object-p (value)
  "Whether VALUE is an object of this model: a plist keyed by strings or symbols,
or the empty object."
  (or (eq value +empty-object+)
      (and (consp value)
           (loop for (key) on value by #'cddr
                 always (%json-key-p key)))))

(defun json-object-field (object name)
  "Return two values: the value NAME holds in OBJECT, and whether it states one.

Both the request bodies this port builds and the payloads it reads are JSON
objects keyed by wire field names, so their keys are strings and GETF cannot
read them.  This is the reader for both.  NAME is matched with EQUAL, so a
string key and a symbol of the same name are different entries, and a second
value is needed because an entry may hold null."
  (if (eq object +empty-object+)
      (values nil nil)
      (loop for (key value) on object by #'cddr
            when (equal key name) return (values value t)
            finally (return (values nil nil)))))
