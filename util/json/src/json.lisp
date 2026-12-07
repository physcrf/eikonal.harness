;;;; json.lisp --- JSON reading and writing over the harness value model
;;;;
;;;; There is no upstream file to port.  `JSON.parse` and `JSON.stringify` are
;;;; part of the JavaScript runtime, and every package that speaks a provider
;;;; wire protocol calls them: an SSE payload is parsed, a request body is
;;;; written, and a durable index file is both.
;;;;
;;;; The reader is COM.INUOE.JZON's, not this file's.  jzon is the JSON library
;;;; this port standardised on, and it owns everything the reading needs: the
;;;; token grammar, string decoding and escape handling, number scanning,
;;;; surrogate pairs, and the errors a malformed document raises.  What this file
;;;; owns is the harness value model, because jzon's model and this port's are
;;;; not the same one:
;;;;
;;;;   object   a plist whose keys are strings or symbols   (jzon: a hash table)
;;;;   array    a general vector                            (the same)
;;;;   null     the symbol CL:NULL                          (the same)
;;;;   false    NIL                                         (the same)
;;;;   true     T                                           (the same)
;;;;   string   a string                                    (the same)
;;;;   number   an integer, or a finite float                (the same)
;;;;
;;;; The atoms are jzon's own, and the one that matters is false.  JavaScript
;;;; tells `false` from `null`, and so must a port that round-trips a provider's
;;;; tool input: a model that sends `{"x": false}` must not have its durable
;;;; argument string rewritten to `{"x": null}`.  NIL is JSON false here, which
;;;; also means Lisp's own truth test answers the same question JSON does — a
;;;; false payload is the false branch of an `if' — and JSON null is the symbol
;;;; `null' instead, a value no truth test can confuse with false.  That is
;;;; jzon's split, and the reason this port took jzon's model rather than
;;;; inventing a marker of its own.
;;;;
;;;; The empty JSON object is still +EMPTY-OBJECT+.  It has to be a value of its
;;;; own because an object is a plist here, and the empty plist is NIL, which is
;;;; now false: a model that calls a tool with no arguments sends `{}`, and
;;;; writing the empty plist would send `false` instead.  +EMPTY-OBJECT+ is a
;;;; keyword, and a keyword is a JSON value here (it denotes the string its name
;;;; spells), so it survives a snapshot in EIKONAL.HARNESS.UTIL.VALUES unchanged.
;;;;
;;;; An object is a plist here, and the order of its entries is the document's,
;;;; which is why the reader drives jzon's *streaming* parser rather than
;;;; `parse': `parse' builds hash tables, which keep no insertion order, and a
;;;; provider payload that is read and written back must keep its entries in the
;;;; order the provider wrote them.  The streaming parser yields begin-object,
;;;; key, value, and end-object events, so the plist is assembled here in the
;;;; order the document spells.
;;;;
;;;; A hash table would also have decided what a repeated key means, and the two
;;;; readings differ.  `JSON.parse` keeps the last value and the first position;
;;;; jzon's hash table keeps the last value and loses the position.  Assembling
;;;; the plist here reproduces `JSON.parse` exactly: an entry that repeats is
;;;; replaced in place rather than appended.
;;;;
;;;; The reading is jzon's and the writing is not, and the reason is a caller.
;;;; jzon has a writer, and it was tried here first, but it escapes text its own
;;;; way: a lone surrogate goes out raw, and a control character's `\uXXXX' uses
;;;; upper-case hex digits.  EIKONAL.HARNESS.CORE.TOOLS quotes a Python string literal with
;;;; this writer, and a tool name carrying a lone surrogate has to come out
;;;; escaped, so the `JSON.stringify' rule — escape C0 and an unpaired surrogate,
;;;; in lower case — is written out here instead.  What reading gains from jzon
;;;; is the lexing and the errors it raises; the writer gains nothing that a
;;;; caller with an escape-set requirement can keep.
;;;;
;;;; Three differences between jzon's reading and the original's runtime, each a
;;;; place where the platform's behaviour does not migrate.
;;;;
;;;;   jzon reports a failure position as a line and a column
;;;;     The original's reader fails with the character offset it reached, and
;;;;     so does this one, but jzon's condition carries a line and a column
;;;;     instead.  %POSITION-FROM-LINE-COLUMN turns one into the other.  jzon's
;;;;     accessors are internal to its package, so the coupling is named in
;;;;     %FAILURE-POSITION rather than left as a `::' at the use site.
;;;;
;;;;   A minus-zero literal reads as a minus-zero float
;;;;     jzon's number scanner answers `-0.0d0' for a leading minus with no
;;;;     fraction and no exponent, where the original's reader, seeing no
;;;;     fraction, answered the integer `0'.  The scanner answers a float there,
;;;;     so a document's `-0' arrives as a float here; `-0.0' and `-0' are the
;;;;     same value to it and cannot be told apart afterwards.
;;;;
;;;;   A lone low surrogate is a string character, not a failure
;;;;     jzon decodes `\uDC00' alone to the surrogate code point, which SBCL's
;;;;     CHARACTER can hold.  The original's reader refused such a document on
;;;;     the way in.  This port follows jzon and reads it, and writing it back
;;;;     escapes it again, so the value round-trips as the text it came from.
;;;;
;;;; One behaviour is copied rather than chosen.  A control character below
;;;; U+0020 must be escaped inside a string, which is the one place the
;;;; original's parser is stricter than its own writer, and jzon's parser is
;;;; strict about it too.

(in-package #:eikonal.harness.util.json)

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
;;; These are the same judgements EIKONAL.HARNESS.UTIL.VALUES makes, kept in step with it by
;;; the round-trip cases in the test suite rather than by a shared call: the
;;; writer would otherwise walk every value twice.

(defconstant +empty-object+ :empty-object
  "The empty JSON object, which the plist model cannot otherwise spell.

An object is a plist here and the empty plist is NIL, which JSON false is
spelled with, so the two cannot be the same value: a model that calls a tool
with no arguments sends `{}`, and writing the empty plist would send `false` to
the provider instead.  The empty object is therefore a keyword of its own,
spelled `{}` and read from `{}`.

A keyword is a JSON value here — it denotes the string its name spells — so
EIKONAL.HARNESS.UTIL.VALUES admits it and it survives a snapshot.")

(defmethod cosmokit:empty-object-p ((value (eql :empty-object)))
  "The one marker this port uses for a JSON empty object.

Registering it on COSMOKIT's protocol lets a consumer that also accepts the
empty plist — Schemastery's object and dict resolvers — ask one predicate instead
of naming this constant.  The specializer spells the keyword literally because an
EQL specializer is not evaluated; +EMPTY-OBJECT+'s value is that same keyword."
  t)

(defun %json-number-p (value)
  "Whether VALUE is a number JSON carries without loss.

An integer qualifies, as does a finite float.  A ratio and a complex have no
JSON spelling, and an infinity or a NaN is what `JSON.stringify` writes as null,
which EIKONAL.HARNESS.UTIL.VALUES refuses outright."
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
a handful of levels, so the bound is never reached by a real document.

jzon's streaming parser holds its own stack, so it has no depth bound to inherit
and this one is enforced while the plist is assembled.  The writer is this file's
own recursion, so it enforces the same number itself, at every container it
opens: one value cannot be writable and unreadable.")

(defun %position-from-line-column (text line column)
  "The character offset TEXT's LINE and COLUMN name, or NIL when unknown.

jzon counts lines and columns from one, and counts a column as the position of
the character it has just consumed.  The offset of a document's first character
is zero, so the column is off by one from it, and every line before LINE adds
its own length plus one for the character that ended it."
  (when (and line column)
    (loop with start = 0
          repeat (1- line)
          for line-feed = (position #\Newline text :start start)
          while line-feed
          do (setf start (1+ line-feed))
          finally (return (+ start (1- column))))))

(defun %failure-position (condition text)
  "The character offset CONDITION names in TEXT, or NIL when it names none.

jzon tracks the cursor as a line and a column and computes them on demand, and
its condition carries the pair.  Both accessors are internal to
COM.INUOE.JZON — it exports the condition but not its readers — so the coupling
is confined to this function: a jzon that renames them breaks here and nowhere
else.  A condition that is not a parse failure names no position and answers NIL."
  (if (typep condition 'com.inuoe.jzon:json-parse-error)
      (%position-from-line-column text
                                  (com.inuoe.jzon::%json-parse-error-line condition)
                                  (com.inuoe.jzon::%json-parse-error-column condition))
      nil))

(defun %failure-message (condition)
  "CONDITION's own text, without the position jzon appends to its report.

A jzon condition is a SIMPLE-ERROR carrying a format control and arguments, and
its report adds a line and a column.  Those are not repeated here because
JSON-ERROR's own report prints the position as an offset."
  (if (typep condition 'simple-condition)
      (apply #'format nil
             (simple-condition-format-control condition)
             (simple-condition-format-arguments condition))
      (princ-to-string condition)))

(defun %translate-failure (condition text)
  "Signal CONDITION again as this reader's JSON-ERROR, pointing into TEXT."
  (error 'json-error
         :message (%failure-message condition)
         :position (%failure-position condition text)))

(defun %read-jzon (parser)
  "The value PARSER's document denotes, assembled in document order.

The events arrive in order, so an object's entries are collected as an alist and
only then turned into a plist.  That keeps the order the document spells, and it
is also what lets a repeated key be replaced in place rather than appended: the
alist is searched with EQUAL and the entry already there takes the new value.
The empty object is the one object the plist cannot spell, so it is the one
value answered as +EMPTY-OBJECT+."
  (let ((stack '())
        (top nil))
    (labels ((attach (value)
               "Attach VALUE to the container being built, or make it the root."
               (if (null stack)
                   (setf top value)
                   (let ((frame (car stack)))
                     (if (eq (first frame) :array)
                         (push value (second frame))
                         (let* ((entries (second frame))
                                (entry (assoc (third frame) entries :test #'equal)))
                           (if entry
                               (setf (cdr entry) value)
                               (setf (second frame)
                                     (nconc entries
                                            (list (cons (third frame) value))))))))))
             (open-container (frame)
               "Begin recording a container, whose shape FRAME describes."
               (when (>= (length stack) +max-depth+)
                 (error 'json-error :message "the document nests too deeply"))
               (push frame stack)))
      (loop
        (multiple-value-bind (event item) (com.inuoe.jzon:parse-next parser)
          (case event
            ((nil) (return top))
            (:value (attach item))
            (:object-key (setf (third (car stack)) item))
            (:begin-array (open-container (list :array '())))
            (:begin-object (open-container (list :object '() nil)))
            (:end-array
             (let ((frame (pop stack)))
               (attach (coerce (nreverse (second frame)) 'vector))))
            (:end-object
             (let* ((frame (pop stack))
                    (entries (second frame)))
               (attach (if entries
                           (loop for (entry-key . entry-value) in entries
                                 append (list entry-key entry-value))
                           +empty-object+))))))))))

(defun json-parse (text)
  "The value TEXT denotes, or a JSON-ERROR naming where it stopped making sense.

TEXT is a string, not bytes: decoding is the transport's business, so this
function never has to decide what to do with a malformed UTF-8 sequence.

Objects read as plists keyed by strings, in the order the document spells, with
a repeated key keeping its first position and its last value.  Arrays read as
general vectors, the atoms as jzon's own: null as the symbol NULL, true as T,
and false as NIL.  Trailing input after the value is a failure, which is what
`JSON.parse` does.

The lexing is jzon's.  An empty document is refused here rather than by jzon,
whose position calculation cannot describe a cursor that never moved, and a
number too large for a double float is refused as this reader's own failure
because jzon reaches it through an arithmetic overflow."
  (when (zerop (length text))
    (error 'json-error :message "unexpected end of input" :position 0))
  (handler-case
      (com.inuoe.jzon:with-parser (parser text :key-fn nil)
        (%read-jzon parser))
    (com.inuoe.jzon:json-error (condition) (%translate-failure condition text))
    (arithmetic-error ()
      (error 'json-error
             :message "a number outside the double-float range"))))

;;; ---------------------------------------------------------------------------
;;; Writing
;;; ---------------------------------------------------------------------------
;;; The writing is this file's own, unlike the reading.  jzon has a writer, and
;;; it was tried here first, but it escapes the text its own way: it leaves a
;;; lone surrogate raw and writes a control character's `\uXXXX' with upper-case
;;; hex digits.  EIKONAL.HARNESS.CORE.TOOLS quotes a Python string literal with this writer
;;; and compares the result against `"a\ud800b"', so a tool name carrying a lone
;;; surrogate has to come out escaped and lower-case.  Reading keeps jzon's
;;; spelling; writing keeps the original's, which is what a caller depends on.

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
`JSON.stringify` writes null for both and EIKONAL.HARNESS.UTIL.VALUES refuses them."
  (unless (%json-number-p value)
    (error 'json-error :message (format nil "~s has no JSON spelling" value)))
  (let ((*read-default-float-format*
          (if (typep value 'double-float) 'double-float 'single-float)))
    (write-string (princ-to-string value) out)))

(defun %check-write-depth (depth)
  "Refuse a container nested deeper than the reader would read back.

DEPTH is the container's own depth, the outermost being zero, so the deepest
value this writer spells holds +MAX-DEPTH+ containers — the same number the
reader accepts.  One past that would be a document this port writes and then
cannot read, and the recursion here would otherwise meet the platform's stack
bound, which is not recoverable, instead of a condition."
  (when (>= depth +max-depth+)
    (error 'json-error :message "the value nests too deeply")))

(defun %write-array (value out depth)
  "VALUE as a JSON array, VALUE being DEPTH containers deep."
  (%check-write-depth depth)
  (write-char #\[ out)
  (loop for index from 0 below (length value)
        do (when (plusp index) (write-char #\, out))
           (%write-json (aref value index) out (1+ depth)))
  (write-char #\] out))

(defun %write-object (value out depth)
  "VALUE as a JSON object, VALUE being DEPTH containers deep.

Entry order is the plist's, and an odd trailing element is written as an entry
holding null, which is how EIKONAL.HARNESS.UTIL.VALUES reads such a plist too."
  (%check-write-depth depth)
  (write-char #\{ out)
  (loop for (key item) on value by #'cddr
        for first = t then nil
        do (unless first (write-char #\, out))
           (cond ((stringp key) (%write-string key out))
                 ((symbolp key) (%write-string (%symbol-spelling key) out))
                 (t (error 'json-error
                           :message (format nil "~s cannot be an object key" key))))
           (write-char #\: out)
           (%write-json item out (1+ depth)))
  (write-char #\} out))

(defun %write-json (value out depth)
  "Write VALUE to OUT as JSON, or fail when it has no JSON spelling.

DEPTH is VALUE's own depth, and only a container reads it: the bound it feeds is
the reader's; see +MAX-DEPTH+."
  (cond ((eq value 'null) (write-string "null" out))
        ((null value) (write-string "false" out))
        ((eq value t) (write-string "true" out))
        ((eq value +empty-object+) (write-string "{}" out))
        ((keywordp value) (%write-string (%symbol-spelling value) out))
        ((stringp value) (%write-string value out))
        ((integerp value) (format out "~d" value))
        ((floatp value) (%write-float value out))
        ((%json-array-p value) (%write-array value out depth))
        ((consp value) (%write-object value out depth))
        (t (error 'json-error :message (format nil "~s has no JSON spelling" value))))
  nil)

(defun json-stringify (value)
  "VALUE written as JSON, or a JSON-ERROR when it has no JSON spelling.

The atoms are the model's own: the symbol NULL is null, NIL is false, T is
true, another keyword is the string its name spells, and a symbol key is that
name too.  An object is a plist, an array a general vector, and anything else
with no JSON spelling — a ratio, a complex, an infinity, a NaN, a symbol that
is not a keyword — is refused rather than written as the null
`JSON.stringify` would produce.  A value nested past +MAX-DEPTH+ containers is
refused too, so this writer cannot spell a document its own reader would not
read back."
  (with-output-to-string (out)
    (%write-json value out 0)))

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

(defun json-null-p (value)
  "Whether VALUE is the JSON null this model spells with the symbol NULL.

NIL is JSON false here, and an absent entry also answers NIL; this predicate names
the third value so a call site does not spell `(eq value 'null)' and drift."
  (eq value 'null))

(declaim (inline json-object-field))

(defun json-object-field (object name)
  "Return two values: the value NAME holds in OBJECT, and whether it states one.

Both the request bodies this port builds and the payloads it reads are JSON
objects keyed by wire field names, so their keys are strings and GETF cannot
read them.  This is the reader for both.  NAME is matched with EQUAL, so a
string key and a symbol of the same name are different entries, and a second
value is needed because an entry may be absent, which answers NIL, and NIL is
also what an entry holding false answers."
  (if (eq object +empty-object+)
      (values nil nil)
      (if (symbolp name)
          ;; The documented rule is that a string key and a symbol of the same
          ;; name are different entries, so a symbol name only ever matches with
          ;; EQ.  That replaces EQUAL's character walk with an identity compare
          ;; on the wire plists that use keyword keys (the hot path).
          (loop for (key value) on object by #'cddr
                when (eq key name) return (values value t)
                finally (return (values nil nil)))
          (loop for (key value) on object by #'cddr
                when (equal key name) return (values value t)
                finally (return (values nil nil))))))

(defun json-field-present-p (object name)
  "Whether OBJECT states NAME, even when its value is NIL (JSON false)."
  (nth-value 1 (json-object-field object name)))
