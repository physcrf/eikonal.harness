;;;; properties.lisp --- randomized properties of the reader and the writer
;;;;
;;;; The cases in json.lisp pin the spellings this port chose; these properties
;;;; pin what has to hold for every value those cases do not name.  The shapes
;;;; that matter here are wide and sparse -- an escape class one code point in a
;;;; thousand reaches, a double whose spelling changes with its exponent band, an
;;;; integer past the range a double holds exactly -- so they are drawn at random
;;;; rather than enumerated.  CL-QUICKCHECK generates the values; FIVEAM owns the
;;;; verdict, so `asdf:test-system' still reports through its exit status.
;;;;
;;;; Five properties hold the reader and the writer against each other:
;;;;
;;;;   a string survives the round trip        every escape class, every code point
;;;;                                           band the writer spells differently
;;;;   a finite double survives it             every exponent band, subnormals too
;;;;   an integer survives it exactly          bignums included
;;;;   a document survives it structurally     arrays, non-empty objects, the four
;;;;                                           atoms the value model distinguishes
;;;;   a value with no JSON spelling is refused rather than written
;;;;
;;;; What the generator will not build, and why:
;;;;
;;;;   an empty plist is not an object
;;;;     NIL is JSON false here, so an object is always non-empty; the empty
;;;;     object is +EMPTY-OBJECT+, which the atom generator draws instead.
;;;;   a quoted list is not a plist
;;;;     `'("a" 1)' is the value `("a" 1)', which is what a caller means, but
;;;;     `('("a" 1))' -- a quoted list *inside* a quoted one -- is the two-element
;;;;     list `(QUOTE (("a" 1)))', which the writer correctly spells as the object
;;;;     `{"quote":{...}}'.  The generators therefore build with LIST and APPEND.
;;;;   an object's keys are distinct, and it is never empty
;;;;     A JSON object cannot hold one key twice: the reader keeps the last, as
;;;;     `JSON.parse' does, so an object drawn with a repeated key would compare
;;;;     two different values.  And an empty plist is NIL, which is false here --
;;;;     the empty object is +EMPTY-OBJECT+, drawn only as an atom.
;;;;   a lone surrogate is left to the fixed cases
;;;;     json.lisp pins its escaping; drawing one here would only re-test that.
;;;;
;;;; These properties say nothing about `JSON.stringify' parity, which is a
;;;; separate open item (log.md §9 item 4, "still needs ECMAScript's
;;;; Number::toString").  Measured against this node, so the item can be picked
;;;; up rather than re-derived -- left is this writer, right is `JSON.stringify':
;;;;
;;;;   1.0d0                1.0                    1
;;;;   1.0d20               1.0e20                 100000000000000000000
;;;;   1.0d21               1.0e21                 1e+21
;;;;   1.0d-6               1.0e-6                 0.000001
;;;;   1.0d-7               1.0e-7                 1e-7
;;;;   5.0d-324             4.9406564584124654e-324 5e-324
;;;;   1.7976931348623157d308 1.7976931348623157e308 1.7976931348623157e+308
;;;;   -0.0d0               -0.0                   0
;;;;   9007199254740993     9007199254740993       9007199254740992
;;;;   0.1d0                0.1                    0.1
;;;;
;;;; The last two lines are not the same kind of gap as the rest: the port's
;;;; value model holds exact integers where the original holds one double, so
;;;; `9007199254740993' has no byte-identical `JSON.stringify' output to match,
;;;; and matching `-0.0' would mean dropping the sign the reader took the trouble
;;;; to keep.  The rest are spelling, which is what Number::toString would fix.
;;;; Every property below is the harness such a change has to keep green.

(in-package #:eikonal.harness.util.json/tests)

(in-suite json-suite)

;;; ---------------------------------------------------------------------------
;;; Generators
;;; ---------------------------------------------------------------------------

(defparameter +property-seed+ 20261013
  "The seed every property binds, so a counterexample reproduces.

A property that wants to look further can bind CL-QUICKCHECK:*NUM-TRIALS* or
*RANDOM-STATE* itself; this is only the default every call starts from.")

(defparameter +control-characters+
  (coerce (loop for code from 0 below #x20 collect (code-char code)) 'vector)
  "Every C0 code point, the class the writer escapes as \\uXXXX or a short form.")

(defparameter +printable-characters+
  (coerce (loop for code from #x20 below #x7f collect (code-char code)) 'vector)
  "Every printable ASCII code point, the class the writer copies through.")

(defun %random-string ()
  "A string drawn from every class the writer treats differently.

Printable ASCII, the two mandatory escapes, C0, and the non-ASCII the writer
copies through -- an NBSP, a BMP ideograph and an astral code point, the last
two because a character wider than a UTF-16 code unit is where a serializer
usually breaks."
  (let ((out (make-string-output-stream))
        (length (random 8)))
    (dotimes (index length)
      (write-char (case (random 8)
                    (0 (aref +printable-characters+
                             (random (length +printable-characters+))))
                    (1 (aref +control-characters+
                             (random (length +control-characters+))))
                    (2 #\")
                    (3 #\\)
                    (4 (code-char #x00a0))
                    (5 (code-char (+ #x4e00 (random #x100))))
                    (6 (code-char (+ #x1f600 (random 64))))
                    (t (aref +printable-characters+
                             (random (length +printable-characters+)))))
                  out))
    (get-output-stream-string out)))

(defun %random-integer ()
  "An integer from every band the writer can meet.

Small, negative, past the range a double holds exactly, and a bignum far past
it: the model holds integers exactly, so every one of them has to come back."
  (case (random 5)
    (0 (random 100))
    (1 (- (random 1000)))
    (2 (+ (expt 2 53) (random 1000)))
    (3 (- (expt 2 53) (random 1000)))
    (t (let ((magnitude (random (expt 10 (1+ (random 40))))))
         (if (zerop (random 2)) magnitude (- magnitude))))))

(defun %random-double ()
  "A finite double, from every band a spelling can fall into.

The five named values are the bands themselves: zero, a negative zero, an
integer-valued double, a value whose digits do not terminate in binary, and the
two ends of the fixed-versus-exponential threshold.  The drawn one covers the
rest, subnormals included, and is bounded so that neither the mantissa nor the
scaling can reach an infinity -- which the writer refuses rather than spells."
  (case (random 8)
    (0 0.0d0)
    (1 -0.0d0)
    (2 1.0d0)
    (3 0.1d0)
    (4 1.0d21)
    (5 1.0d-7)
    (6 5.0d-324)
    (t (scale-float (float (1+ (random (expt 2 53))) 1.0d0)
                    (- (random 2041) 1080)))))

(defun %random-atom ()
  "A value the writer spells without a container.

The four atoms are the ones the model tells apart: true, false, null and the
empty object, each of which has its own spelling and none of which is the
other under EQUAL."
  (case (random 7)
    (0 (%random-string))
    (1 (%random-integer))
    (2 (%random-double))
    (3 t)
    (4 nil)
    (5 'null)
    (6 +empty-object+)))

(defun %random-object (depth)
  "A non-empty object DEPTH containers deep, whose keys are distinct.

DISTINCT is the JSON model, not a convenience: the reader answers the last entry
of a repeated key, exactly as `JSON.parse' does, so a generator that drew the
same key twice would hand the comparison an object the writer is right to spell
once.  The empty-draw fallback keeps the object non-empty, because an empty plist
is NIL here, which is false."
  (let ((keys '())
        (entries '()))
    (loop repeat (1+ (random 3))
          for key = (%random-string)
          unless (member key keys :test #'string=)
            do (push key keys)
               (push key entries)
               (push (%random-document depth) entries))
    (if entries
        (nreverse entries)
        (list (%random-string) (%random-document depth)))))

(defun %random-document (depth)
  "A document DEPTH containers deep, holding arrays and non-empty objects.

Depth is bounded because the writer enforces the reader's own bound; an empty
vector is drawn and an empty object is not (see the file header)."
  (if (or (>= depth 3) (< (random 3) 2))
      (%random-atom)
      (case (random 2)
        (0 (coerce (loop repeat (random 4)
                         collect (%random-document (1+ depth)))
                   'vector))
        (t (%random-object (1+ depth))))))

(defun %random-unwritable ()
  "A value with no JSON spelling.

A ratio, a complex, a symbol that is not a keyword, an octet vector (a
specialized array rather than a general one), an object whose key is not a
string, and an infinity -- one representative of each refusal the writer
states."
  (case (random 6)
    (0 1/2)
    (1 #c(1 2))
    (2 'plain-symbol)
    (3 (make-array 2 :element-type '(unsigned-byte 8)))
    (4 (list (list 1 2) 3))
    (5 sb-ext:double-float-positive-infinity)))

(cl-quickcheck:define (a-json-string)
  "A random string; see %RANDOM-STRING."
  (%random-string))

(cl-quickcheck:define (a-json-integer)
  "A random integer; see %RANDOM-INTEGER."
  (%random-integer))

(cl-quickcheck:define (a-json-double)
  "A random finite double; see %RANDOM-DOUBLE."
  (%random-double))

(cl-quickcheck:define (a-json-document)
  "A random document; see %RANDOM-DOCUMENT."
  (%random-document 0))

(cl-quickcheck:define (an-unwritable-value)
  "A random value with no JSON spelling; see %RANDOM-UNWRITABLE."
  (%random-unwritable))

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defun %refused-p (value)
  "Whether the writer refuses VALUE instead of spelling it."
  (handler-case (progn (json-stringify value) nil)
    (json-error () t)))

(defmacro %properties ((trials &body bindings) &body body)
  "Run BODY as one CL-QUICKCHECK property over BINDINGS, TRIALS cases each.

CL-QUICKCHECK reports to *STANDARD-OUTPUT* as it runs; the report is captured
here and handed to FIVEAM as the failure's reason, so a passing property stays
quiet and a failing one shows the counterexample, its bindings and the seed.
The random state is bound to +PROPERTY-SEED+ so the same cases run every time,
which is what makes a failure in CI reproducible locally."
  `(let ((cl-quickcheck:*num-trials* ,trials)
         (cl-quickcheck:*loud* nil)
         (*random-state* (sb-ext:seed-random-state +property-seed+)))
     (let ((report "") (passed nil))
       (setf report
             (with-output-to-string (*standard-output*)
               (setf passed
                     (cl-quickcheck:quickcheck
                      (cl-quickcheck:for-all ,bindings ,@body)))))
       (is (not (null passed)) "~&~a" report))))

;;; ---------------------------------------------------------------------------
;;; The properties
;;; ---------------------------------------------------------------------------

(test a-string-survives-the-round-trip
  (%properties (200 (text a-json-string))
    ;; The text comes back character for character, whatever class each one was
    ;; drawn from.
    (cl-quickcheck:test (string= text (json-parse (json-stringify text))))
    ;; And the literal itself carries no raw C0 character, which JSON forbids
    ;; unescaped: a writer that copied one through would produce a document this
    ;; port's own reader refuses.
    (cl-quickcheck:test
     (every (lambda (character) (>= (char-code character) #x20))
            (json-stringify text)))))

(test a-finite-double-survives-the-round-trip
  ;; The digits are the ones that read back to the same double -- the claim the
  ;; writer's own docstring makes, here over the whole exponent range.
  (%properties (200 (value a-json-double))
    (cl-quickcheck:test
     (let ((parsed (json-parse (json-stringify value))))
       (and (floatp parsed) (= value parsed))))))

(test an-integer-survives-the-round-trip
  (%properties (200 (value a-json-integer))
    (cl-quickcheck:test (eql value (json-parse (json-stringify value))))))

(test a-document-survives-the-round-trip
  ;; Structural, not textual: arrays come back as vectors and objects as plists
  ;; with the same entries in the same order, so the comparison is the suite's own
  ;; element-wise SAME rather than a text equality that would hide a key renamed
  ;; to something with the same length.
  (%properties (200 (value a-json-document))
    (cl-quickcheck:test (same value (json-parse (json-stringify value))))))

(test a-value-without-a-json-spelling-is-refused
  ;; The writer never silently abbreviates a value it cannot spell.
  (%properties (200 (value an-unwritable-value))
    (cl-quickcheck:test (%refused-p value))))
