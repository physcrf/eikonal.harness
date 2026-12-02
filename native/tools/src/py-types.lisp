;;;; py-types.lisp --- the Python SDK text the model programs against
;;;;
;;;; Port of @deepseek-ai/dsh-tools (src/py-types.ts).  The Python flavor of the
;;;; same projection TS-TYPES.LISP renders: under `mode: ptc' the native tool
;;;; schemas are omitted from the request, so this generated SDK is the model's
;;;; only source for each tool's argument names, required fields, types,
;;;; descriptions, and canonical output.  An object-shaped argument or output
;;;; therefore renders as one named `TypedDict' per tool, and per nested object,
;;;; rather than an opaque `dict[str, Any]'.
;;;;
;;;; The identifier question, which is what most of this file's length is about.
;;;; The original asks two Unicode properties of a name — `XID_Start' and
;;;; `XID_Continue' — plus NFKC stability, and reads them out of the running
;;;; engine's tables.  Neither property is exposed by SBCL, so this port derives
;;;; them:
;;;;
;;;;   XID_Start       the general categories Lu/Ll/Lt/Lm/Lo/Nl, plus the six
;;;;                   Other_ID_Start code points
;;;;   XID_Continue    XID_Start plus Mn/Mc/Nd/Pc, plus Other_ID_Continue, plus
;;;;                   U+200C and U+200D (which the property gained in Unicode
;;;;                   15.1), and `_' is a legal head by the grammar too
;;;;
;;;; NFKC is `SB-UNICODE:NORMALIZE-STRING' with `:NFKC', which SBCL does ship,
;;;; and the stability test is the round trip.  What that leaves is a table
;;;; version: the properties and the normalization are the ones SBCL was built
;;;; against, where the original read the engine's.  That skew is the subject of
;;;; the original's own docstring — it names four code points whose property
;;;; arrived after CPython's tables — so the honest port is one that says which
;;;; table it reads rather than one that pretends there is no table.
;;;;
;;;; Two further differences, each with a visible cost.
;;;;
;;;;   Case mapping is one character, not a full mapping
;;;;     `toUpperCase()' may return several characters (`ﬁ' becomes `FI'), while
;;;;     CHAR-UPCASE returns one.  A class name derived from such a head
;;;;     therefore differs from the original's: `ﬁnd' becomes `FindArgs' here,
;;;;     where the original emitted `FIndArgs'.  Both name a class the SDK then
;;;;     references consistently, so the emitted block stays correct.
;;;;
;;;;   The class-name cap counts characters, not UTF-16 code units
;;;;     The original slices at 120 code units and drops a half-cut surrogate
;;;;     pair; a Common Lisp string is a sequence of code points, so a name of
;;;;     astral characters caps later here (120 characters, not 120 code units),
;;;;     and there is no pair to cut.  The property the cap buys — that a deep
;;;;     chain of single-field objects costs linear, not quadratic, text — is
;;;;     unchanged.
;;;;
;;;; Where this port departs from the original, and why.
;;;;
;;;;   The union is a lazy document
;;;;     The original joins a union's branches with `+', which V8 turns into a
;;;;     rope, so a deep `oneOf' chain materializes once at the root rather than
;;;;     at every level.  A Common Lisp string has no such representation, so the
;;;;     walk keeps a document — a union is `(:UNION BEFORE " | " AFTER)' — and
;;;;     %DOC-FLATTEN materializes it once, iteratively.  The walk stays linear
;;;;     in schema depth, which is what the deep-chain cases pin.
;;;;
;;;;   The `catches' flag
;;;;     The original's frames carry a flag, because reading a property twice
;;;;     through a getter can throw.  A plist has no getter, so there is nothing
;;;;     to catch and no value to read twice.  The frames themselves stay: the
;;;;     walk is iterative because a single tool schema may nest a hundred
;;;;     thousand deep, which is past what the call stack holds.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +py-reserved+ '("False" "None" "True" "and" "as" "assert" "async" "await" "break" "class"
    "continue" "def" "del" "elif" "else" "except" "finally" "for" "from" "global"
    "if" "import" "in" "is" "lambda" "nonlocal" "not" "or" "pass" "raise"
    "return" "try" "while" "with" "yield"
    ;; Not a keyword, but CPython refuses to assign it at compile time, which is
    ;; what a TypedDict field, a parameter name, and a keyword argument all are.
    "__debug__")
  :test #'equalp
  :documentation "Python hard keywords, plus the one name CPython refuses to assign.

The soft keywords (`match', `case', `type', `_') are deliberately absent: each is
special in exactly one syntactic position, so a `match' field and a `match'
method are both legal, and including them would degrade common regex and search
fields for nothing.")

(alexandria:define-constant +py-typing-order+ '("Any" "Literal" "NotRequired" "Protocol" "TypedDict")
  :test #'equalp
  :documentation "The `typing' symbols this file may emit, in the deterministic import order.")

(alexandria:define-constant +max-class-name-base+ 120
  :test #'equalp
  :documentation "Longest class-name base emitted, which keeps a deep chain's names linear in depth.")

(alexandria:define-constant +max-list-nesting+ 180
  :test #'equalp
  :documentation "Deepest `list[' nesting emitted before the item type degrades to `Any'.

CPython's tokenizer rejects a logical line holding more than two hundred
open brackets, so a deeper array chain would render a block that is not valid
Python at all — the same failure the docstring escaping exists to prevent.  This
is a property of the target language, not a deployment choice, so it is fixed.")

(defparameter +py-sdk-instructions+
  (format nil "## Writing code for run_code~%~%~
`run_code` takes two required arguments: `code` — the body of an async Python function (top-level `await` and `return` both work) — and `description`, a short summary of what the program does. At run time exactly two of the names declared below are bound: `tools` and `ToolCallError`. Everything else is a STATIC STUB describing argument and return types — in particular the `TypedDict` classes do NOT exist at run time, so build arguments as plain `dict`/`list` JSON values: `await tools.name({\"field\": 1})`, never `FooArgs(field=1)`, which raises `NameError`. Inside the program:~%~%~
- Call tools as `await tools.name(args)` — subscript access for exotic, reserved, or underscore-leading names: `await tools[\"my-tool\"](args)`. Every call resolves to the tool's typed canonical JSON value (each method's return type below). Tool arguments must be lossless JSON.~%~
- A FAILED tool call raises `ToolCallError`, whose `toolName` identifies the failed tool and whose message is human-readable — wrap in `try/except` to handle and continue.~%~
- Independent read-only calls MAY overlap under `asyncio.gather` (safe calls run concurrently; mutating calls run alone, in submission order). Sequence dependent work with `await`.~%~
- Emit the run's answer with `print(...)` and/or a top-level `return <value>`; the returned value must be lossless JSON. Only what you print and return is program output. A successful tool result containing an image is attached after the run so you can inspect it on the next step; every other intermediate result stays out of the conversation, so extract just what you need.~%~%~
The available tools:")
  "The fixed Python-flavored usage contract, pinned byte for byte.")

;;; ---------------------------------------------------------------------------
;;; The identifier judgement
;;; ---------------------------------------------------------------------------

(defun %other-id-start-p (code)
  "Whether CODE is one of the six Other_ID_Start code points."
  (member code '(#x1885 #x1886 #x2118 #x212E #x309B #x309C)))

(defun %other-id-continue-p (code)
  "Whether CODE is one of the six Other_ID_Continue code points."
  (member code '(#xB7 #x387 #x1369 #x1370 #x1371 #x19DA)))

(defun %xid-start-p (character)
  "Whether CHARACTER may start an identifier, to the standard this port reads.

See the file header for what `XID_Start' is derived from here, and for the one
thing the derivation cannot carry: which Unicode version the table is."
  (or (%other-id-start-p (char-code character))
      (member (sb-unicode:general-category character) '(:lu :ll :lt :lm :lo :nl))))

(defun %xid-continue-p (character)
  "Whether CHARACTER may continue an identifier, to the standard this port reads.

U+200C and U+200D are named because the property admits them as of Unicode 15.1
and their general category (`Cf') is in none of the classes above."
  (or (%xid-start-p character)
      (%other-id-continue-p (char-code character))
      (member (char-code character) '(#x200C #x200D))
      (member (sb-unicode:general-category character) '(:mn :mc :nd :pc))))

(defun %nfkc (text)
  "TEXT normalized to NFKC, which SBCL does implement."
  (sb-unicode:normalize-string text :nfkc))

(defun %bare-identifier-p (name)
  "Whether NAME can be emitted as a bare Python identifier.

Two separate conditions, as in the original.  The grammar's own, that the name
is `xid_start xid_continue*' (with `_' admitted at the head).  And NFKC
stability, because CPython normalizes identifiers at compile time while the
harness compares a JSON key as written: `ﬁeld' would be declared and reachable as
`field', a key the tool never accepts, and two keys that normalize together would
collapse into one declaration.  A name that fails either takes the subscript
path, which carries its exact characters."
  (and (plusp (length name))
       (or (char= (char name 0) #\_) (%xid-start-p (char name 0)))
       (loop for index from 1 below (length name)
             always (%xid-continue-p (char name index)))
       (string= name (%nfkc name))))

;;; ---------------------------------------------------------------------------
;;; Text helpers
;;; ---------------------------------------------------------------------------

(defun %py-pad (indent)
  "INDENT levels of four-space indentation, which is PEP 8's step."
  (make-string (* 4 indent) :initial-element #\Space))

(defun %py-whitespace-p (character)
  "Whether CHARACTER is one of the whitespace characters a description collapses.

The same ECMAScript `\\s' the TypeScript projection folds, and for the same
reason: what the collapse has to be stable against is the text the original
produced, which folded that set and not Common Lisp's."
  (or (member character '(#\Space #\Tab #\Newline #\Return #\Page #\Vt) :test #'char=)
      (member (char-code character) '(#xA0 #x1680 #x2028 #x2029 #x202F #x205F #x3000 #xFEFF))
      (<= #x2000 (char-code character) #x200A)))

(defun %py-collapse-whitespace (text)
  "TEXT with every run of whitespace folded to one space, and the ends trimmed."
  (with-output-to-string (out)
    (let ((pending nil)
          (started nil))
      (loop for character across text
            do (cond ((%py-whitespace-p character) (setf pending t))
                     (t (when (and pending started) (write-char #\Space out))
                        (setf pending nil started t)
                        (write-char character out)))))))

(defun %unprintable-p (character)
  "Whether CHARACTER is a Cc control that survives the whitespace collapse.

TAB, LF, VT, FF and CR are absent because the collapse already folded them.  The
rest of C0, DEL, and the whole C1 block reach this rule, and they are not
hypothetical input: they are what Windows-1252 bytes 0x80 to 0x9F become when
decoded as Latin-1.  CPython refuses a NUL anywhere in source at all, and the
others would be invisible in the emitted text."
  (let ((code (char-code character)))
    (or (<= #x00 code #x08) (<= #x0E code #x1F) (<= #x7F code #x9F))))

(defun %lone-surrogate-p (character)
  "Whether CHARACTER is an unpaired surrogate code point.

A well-formed pair is one astral code point in this port, so this tests the lone
ones: Python source must be UTF-8-encodable and a lone surrogate is not."
  (let ((code (char-code character)))
    (<= #xD800 code #xDFFF)))

(defun %py-hex (digits value)
  "VALUE as a `\\xNN' (DIGITS 2) or `\\uNNNN' (DIGITS 4) lowercase escape.

SBCL prints `~x' in uppercase and the original's escapes are lowercase, so the
case is set here rather than left to the directive."
  (concatenate 'string
               (if (= digits 2) "\\x" "\\u")
               (string-downcase (format nil "~v,'0x" digits value))))

(defun %describe (schema)
  "The collapsed one-line DESCRIPTION of SCHEMA, or NIL when it carries none.

Controls surviving the collapse are rendered as `\\xNN' escapes and lone
surrogates as `\\uNNNN' ones, because neither may appear in Python source.  A
description that collapses to nothing is treated as absent: it documents the node
no better than a missing one, and emitting it would leave an empty docstring or a
bare comment."
  (let ((description (%field schema "description")))
    (when (stringp description)
      (let ((collapsed (%py-collapse-whitespace description)))
        (when (plusp (length collapsed))
          (with-output-to-string (out)
            (loop for character across collapsed
                  do (cond ((%unprintable-p character)
                            (write-string (%py-hex 2 (char-code character)) out))
                           ((%lone-surrogate-p character)
                            (write-string (%py-hex 4 (char-code character)) out))
                           (t (write-char character out))))))))))

(defun %py-doc-lines (description indent)
  "One-line docstring for a tool DESCRIPTION, or no lines when there is none.

Backslashes are doubled first and every quote escaped, so a description ending in
a quote or in an odd backslash cannot merge with, or escape, the closing triple
quote — which would make the whole generated block invalid Python."
  (let ((collapsed (%describe (list "description" description))))
    (when collapsed
      (list (format nil "~a\"\"\"~a\"\"\"" (%py-pad indent)
                    (with-output-to-string (out)
                      (loop for character across collapsed
                            do (cond ((char= character #\\) (write-string "\\\\" out))
                                     ((char= character #\") (write-string "\\\"" out))
                                     (t (write-char character out))))))))))

;;; ---------------------------------------------------------------------------
;;; Class names
;;; ---------------------------------------------------------------------------

(defun %camel-case (raw)
  "CamelCase RAW into a Python type identifier.

Non-identifier characters split words, `_' splits too, and a head that cannot
start an identifier takes a `Tool' prefix.  Unicode survives, so a `路径' field
yields a `路径'-based class name rather than collapsing to the bare prefix.

The result is normalized last, after the prefix decision, because the prefix
creates a seam of its own: `Tool' ends in a letter a combining mark can compose
with, so normalizing only the part being prefixed would emit a name CPython
compiles into a different symbol.

The head capitalization is CHAR-UPCASE, which maps one character to one
character; see the file header for what that costs."
  (let ((parts '())
        (current '()))
    (labels ((flush ()
               (when current
                 (push (coerce (nreverse current) 'string) parts)
                 (setf current '()))))
      (loop for character across raw
            do (if (or (char= character #\_) (not (%xid-continue-p character)))
                   (flush)
                   (push character current)))
      (flush))
    (let* ((joined (%nfkc (format nil "~{~a~}"
                                  (mapcar (lambda (part)
                                            (concatenate 'string
                                                         (string (char-upcase (char part 0)))
                                                         (subseq part 1)))
                                          (nreverse parts))))))
      (if (and (plusp (length joined)) (%xid-start-p (char joined 0)))
          joined
          (%nfkc (concatenate 'string "Tool" joined))))))

(defun %cap-class-name-base (base)
  "Cap BASE at MAX-CLASS-NAME-BASE characters.

Capping keeps each name, and the total emitted text, linear in schema depth: a
child name derives from its parent's, so an unbounded base would grow one segment
per level."
  (if (<= (length base) +max-class-name-base+)
      base
      (subseq base 0 +max-class-name-base+)))

(defstruct (py-render-state (:constructor %make-py-render-state))
  "What one rendering accumulates: the class declarations in emission order, the
names already taken, the per-base collision counter, and the typing symbols used."
  (classes '())
  (used (make-hash-table :test #'equal))
  (counters (make-hash-table :test #'equal))
  (typing '()))

(defun %use-typing (state symbol)
  "Record that STATE's rendering needs SYMBOL from the `typing' module."
  (pushnew symbol (py-render-state-typing state) :test #'string=))

(defun %allocate-class-name (base state)
  "Reserve a unique class name from BASE, suffixing 2, 3, … on collision.

The base is capped first, and collisions resume from the per-base counter rather
than rescanning from 2, so a deep chain sharing one capped base stays constant
work per allocation."
  (let* ((capped (%cap-class-name-base base))
         (used (py-render-state-used state))
         (name capped))
    (when (gethash capped used)
      (let ((counter (gethash capped (py-render-state-counters state))))
        (unless counter (setf counter 2))
        (loop while (gethash (format nil "~a~d" capped counter) used)
              do (incf counter))
        (setf name (format nil "~a~d" capped counter))
        (setf (gethash capped (py-render-state-counters state)) (1+ counter))))
    (setf (gethash name used) t)
    name))

(defun %child-class-name (base segment)
  "Append SEGMENT to a parent class-name BASE, capping the result.

Capping at propagation keeps each level constant work, and the join is normalized
because two separately normalized parts need not compose into a normalized one: a
Hangul L jamo ending one part and a V jamo starting the next compose across the
join, so an unnormalized name would differ from the symbol CPython compiles — and
two byte-distinct names could then fold onto one, which the raw-byte dedup of
USED would not see."
  (%cap-class-name-base (%nfkc (concatenate 'string base segment))))

;;; ---------------------------------------------------------------------------
;;; One schema node to one Python type annotation
;;; ---------------------------------------------------------------------------

(defun %py-scalar (value)
  "Render one validated scalar as Python literal text.

A JSON null cannot reach here: the `null' type renders as `None', and the
validator refuses a null const or enum entry on every other scalar type, so NIL
is a boolean false and nothing else.  An integral
number is written as its exact digits — a Common Lisp integer is arbitrary
precision, so there is no beyond-safe-range case to widen, and a float that
holds an integer exactly is written as that integer so the digits name a value a
program can actually pass.  Everything else, including a string, is written by
the JSON writer, whose escapes are also Python escapes denoting the same
character, so the emitted literal both parses and decodes back to the value the
schema declared."
  (cond ((eq value t) "True")
        ((null value) "False")
        ((and (floatp value) (= value (fround value))) (format nil "~d" (truncate value)))
        (t (json-stringify value))))

(defun %render-py-constrained-scalar (node broad state)
  "Render a validated scalar's CONST or ENUM as `Literal[...]', or the broad type.

A non-integral number const or enum emits a float literal (`Literal[1.5]'), which
PEP 586 would not admit — a deliberate deviation, since the stub is advisory
prompt text and keeping the exact value communicates the constraint."
  (cond ((%stated-p node "const")
         (%use-typing state "Literal")
         (format nil "Literal[~a]" (%py-scalar (%field node "const"))))
        ((%stated-p node "enum")
         (%use-typing state "Literal")
         (format nil "Literal[~{~a~^, ~}]"
                 (loop for value across (%field node "enum") collect (%py-scalar value))))
        (t broad)))

(defun %typable-field-p (name)
  "Whether NAME can be declared as a class-syntax TypedDict field.

A name that is not a legal attribute is inexpressible as one, and a
leading-double-underscore non-dunder name would be name-mangled inside class
syntax, describing a different JSON key than the registered schema."
  (and (%bare-identifier-p name)
       (not (member name +py-reserved+ :test #'string=))
       (not (and (<= 2 (length name))
                 (string= "__" name :end2 2)
                 (not (string= "__" name :start2 (- (length name) 2)))))))

(defun %doc-flatten (doc)
  "DOC's text: a string, or a union document materialized with an explicit stack.

A union is kept lazy because joining the accumulated text at every level of a
deep `oneOf' chain would be quadratic — the original leans on the engine's rope
strings for the same reason.  The work list keeps the flatten itself iterative,
so a hundred-thousand-deep document cannot exhaust the call stack."
  (if (stringp doc)
      doc
      (with-output-to-string (stream)
        (let ((stack (list doc)))
          (loop while stack
                for item = (pop stack)
                do (cond ((stringp item) (write-string item stream))
                         ((consp item)
                          (dolist (part (nreverse (cdr item)))
                            (push part stack)))))))))

(defstruct (py-frame (:constructor %make-py-frame (schema class-name list-depth)))
  "One level of the explicit render walk.

The frame carries what the original's frame carries: the node, the class name it
would declare, the open `list[' brackets around it, the children still to visit,
the types they produced, and — once an object has one — the name it allocated."
  (schema nil)
  (class-name "")
  (list-depth 0)
  (phase :start)
  (kind nil)
  (node nil)
  (children '())
  (child-types '())
  (entries '())
  (allocated nil))

(defun %start-py-frame (frame state in-context-p)
  "Advance FRAME past its `start' phase.

Answers the finished type for a node that needs no children, or NIL when FRAME's
children were scheduled and the walk continues into them."
  (let* ((schema (py-frame-schema frame))
         (class-name (py-frame-class-name frame))
         (one-of (%field schema "oneOf"))
         (type (%field schema "type")))
    (cond
      (one-of
       ;; A union renders as `A | B' — no brackets of its own, so the branches
       ;; inherit the enclosing list depth unchanged, and its length is
       ;; deliberately uncapped: a long chain is grammatically valid Python, and
       ;; only one interpreter's compile recursion would refuse it.
       (setf (py-frame-kind frame) :one-of)
       (setf (py-frame-children frame)
             (loop for index from 0 below (length one-of)
                   collect (list (aref one-of index)
                                 (%child-class-name class-name (format nil "~d" (1+ index)))
                                 (py-frame-list-depth frame))))
       nil)
      ((null type)
       (%use-typing state "Any")
       "Any")
      ((equal type "string") (%render-py-constrained-scalar schema "str" state))
      ((equal type "number") (%render-py-constrained-scalar schema "float" state))
      ((equal type "integer") (%render-py-constrained-scalar schema "int" state))
      ((equal type "boolean") (%render-py-constrained-scalar schema "bool" state))
      ((equal type "null") "None")
      ((equal type "array")
       (let ((items (%field schema "items")))
         (cond ((null items)
                (%use-typing state "Any")
                "list[Any]")
               ((>= (py-frame-list-depth frame) +max-list-nesting+)
                ;; One more `list[' would push the annotation past the tokenizer's
                ;; open-bracket limit, so the chain degrades to an annotation that
                ;; at least parses.
                (%use-typing state "Any")
                "Any")
               (t (setf (py-frame-kind frame) :array)
                  (setf (py-frame-children frame)
                        (list (list items class-name (1+ (py-frame-list-depth frame)))))
                  nil))))
      ((equal type "object") (%start-py-object-frame frame state in-context-p))
      (t (%use-typing state "Any")
         "Any"))))

(defun %start-py-object-frame (frame state in-context-p)
  "Start an object FRAME: declare its TypedDict, or degrade it.

An object with no properties is not an unknown shape: an open one is any dict,
while a closed one declares an empty TypedDict so `no key accepted' survives into
the SDK.  A field name that cannot be a class-syntax TypedDict field degrades the
whole object, because there is no way to declare it as one."
  (let* ((schema (py-frame-schema frame))
         (entries (%object-entries (%field schema "properties")))
         (closed (%closed-object-p schema)))
    (cond
      ((or (not in-context-p)
           (not (every #'%typable-field-p (mapcar #'car entries))))
       (%use-typing state "Any")
       "dict[str, Any]")
      ((and (null entries) (not closed))
       (%use-typing state "Any")
       "dict[str, Any]")
      (t
       (let ((name (%allocate-class-name (py-frame-class-name frame) state)))
         (setf (py-frame-kind frame) :typed-dict)
         (setf (py-frame-node frame) schema)
         (setf (py-frame-allocated frame) name)
         (%use-typing state "TypedDict")
         (setf (py-frame-entries frame) entries)
         ;; A field annotation is its own logical line, so nesting restarts at 1,
         ;; reserving the bracket an optional field's `NotRequired[...]' wraps
         ;; around it.
         (setf (py-frame-children frame)
               (loop for entry in entries
                     collect (list (cdr entry)
                                   (%child-class-name name (%camel-case (car entry)))
                                   1)))
         nil)))))

(defun %assemble-py-frame (frame state)
  "Assemble FRAME's type once all of its children have finished."
  (let ((child-types (nreverse (py-frame-child-types frame))))
    (case (py-frame-kind frame)
      (:one-of
       ;; Kept lazy: a deep chain joins once, at the root, not at every level.
       (let ((doc nil)
             (first t))
         (dolist (child child-types doc)
           (setf doc (if first child (list :union doc " | " child)))
           (setf first nil))))
      (:array
       (format nil "list[~a]" (%doc-flatten (or (first child-types) "Any"))))
      (:typed-dict
       (%assemble-py-typed-dict frame child-types state))
      (t nil))))

(defun %assemble-py-typed-dict (frame child-types state)
  "Emit FRAME's TypedDict declaration and answer its name.

Assembled after the children, so any nested class this one references is already
declared when its own block is emitted — declaration order is reference order."
  (let* ((node (py-frame-node frame))
         (name (py-frame-allocated frame))
         (entries (py-frame-entries frame))
         (required (%field node "required"))
         (lines (list (format nil "class ~a(TypedDict):" name))))
    (flet ((emit (line) (setf lines (nconc lines (list line)))))
      (loop for entry in entries
            for child-type in child-types
            do (let* ((field (car entry))
                      (description (%describe (cdr entry))))
                 (when description
                   (emit (format nil "~a# ~a" (%py-pad 1) description)))
                 (if (and (vectorp required)
                          (position field required :test #'equal))
                     (emit (format nil "~a~a: ~a" (%py-pad 1) field (%doc-flatten child-type)))
                     (progn (%use-typing state "NotRequired")
                            (emit (format nil "~a~a: NotRequired[~a]"
                                          (%py-pad 1) field (%doc-flatten child-type)))))))
      ;; TypedDict syntax cannot express openness, so an open object states it
      ;; in-band.
      (unless (%closed-object-p node)
        (emit (format nil "~a# Additional keys beyond those declared are allowed." (%py-pad 1))))
      ;; A class body cannot be empty, and a declared emptiness is the
      ;; information.
      (when (= (length lines) 1)
        (emit (format nil "~apass" (%py-pad 1)))))
    (push (format nil "~{~a~^~%~}" lines) (py-render-state-classes state))
    name))

(defun %render-py-type (schema class-name state list-depth in-context-p)
  "Map one JSON-Schema node to a Python type expression, collecting what it needs.

SCHEMA is trusted to have passed ASSERT-SUPPORTED-JSON-SCHEMA: the entry points
assert the whole tree once and then trust it, which is the original's contract
for this walk too.  A malformed node past that point degrades to `Any' rather
than signalling, because this text is assembled into a request.

CLASS-NAME names an object node with properties, and prefixes its nested objects;
IN-CONTEXT-P is whether the walk has somewhere to declare a class at all, which is
what the context-free entry point turns false.

The walk is iterative — one explicit frame per node, as the original's is — so a
schema nested a hundred thousand deep cannot exhaust the call stack.  The answer
is a document rather than necessarily a string: see %DOC-FLATTEN."
  (handler-case
      (progn
        (assert-supported-json-schema schema)
        (let ((frames (list (%make-py-frame schema class-name list-depth)))
              (result "Any"))
          ;; FRAMES is threaded by POP in this loop's own body, never inside a
          ;; helper: a helper's parameter would be a private binding, and the pop
          ;; would not reach this stack.
          (loop while frames
                for frame = (car frames)
                do (if (eq (py-frame-phase frame) :children)
                       (let ((children (py-frame-children frame)))
                         (if children
                             (progn
                               (setf (py-frame-children frame) (cdr children))
                               (destructuring-bind (child-schema child-name child-depth)
                                   (car children)
                                 (push (%make-py-frame child-schema child-name child-depth)
                                       frames)))
                             ;; The frame is done: pop it and deliver its type to
                             ;; its parent, or make it the walk's result at the root.
                             (let ((done (%assemble-py-frame frame state)))
                               (pop frames)
                               (if frames
                                   (push done (py-frame-child-types (car frames)))
                                   (progn (setf result done) (return))))))
                       (progn
                         (setf (py-frame-phase frame) :children)
                         (let ((done (%start-py-frame frame state in-context-p)))
                           (when done
                             (pop frames)
                             (if frames
                                 (push done (py-frame-child-types (car frames)))
                                 (progn (setf result done) (return))))))))
          result))
    (error ()
      (%use-typing state "Any")
      "Any")))

(defun %render-py-entry (schema class-name state in-context-p)
  "Assert one schema and render it to text, degrading the position to `Any' on any refusal.

The original asserts the whole tree once, before anything is emitted, and its
`catch' is what turns an unsupported or malformed schema into `Any' rather than a
failed assembly — the same stance the TypeScript projection takes with `unknown'."
  (handler-case
      (progn (assert-supported-json-schema schema)
             (%doc-flatten (%render-py-type schema class-name state 0 in-context-p)))
    (error ()
      (%use-typing state "Any")
      "Any")))

(defun json-schema-to-py (schema)
  "Map one JSON-Schema node to a context-free Python type expression.

Handles every unified schema construct, and returns `Any' for an unsupported or
malformed schema rather than signalling.  An object with properties degrades to
`dict[str, Any]' here: naming a TypedDict requires the render context
RENDER-TOOLS-SDK-PY supplies, and there is none in a context-free call."
  (%render-py-entry schema "" (%make-py-render-state) nil))

;;; ---------------------------------------------------------------------------
;;; The whole SDK section
;;; ---------------------------------------------------------------------------

(defun %py-method-line (name arguments output)
  "The `async def' line for one tool, with its stub body."
  (format nil "~aasync def ~a(self, args: ~a) -> ~a" (%py-pad 1) name arguments output))

(defun render-tools-sdk-py (schemas &key (program-format :function-body))
  "Render the full `tools:sdk' section under a Python PTC runtime.

One named `TypedDict' per tool argument or output object, and per nested object,
plus one awaitable method per visible tool on a `Tools' protocol.  The `typing'
import line lists exactly the symbols the render used.  It is deterministic:
tools are emitted in lexicographic name order, class declarations precede the
protocol, and a nested class precedes the parent that references it.

PROGRAM-FORMAT is accepted for the uniform renderer interface but does not vary
the text: unlike TypeScript, Python has no REPL flavor to render differently."
  (declare (ignore program-format))
  (let* ((sorted (stable-sort (copy-list schemas) #'string< :key #'%tool-name-of))
         (state (%make-py-render-state))
         (members '())
         (statements 0))
    (%use-typing state "Protocol")
    (dolist (schema sorted)
      (let* ((name (%field schema "name"))
             (argument-type (%render-py-entry (%field schema "parameters")
                                             (concatenate 'string (%camel-case name) "Args")
                                             state t))
             (output-type (%render-py-entry (%field schema "output")
                                            (concatenate 'string (%camel-case name) "Output")
                                            state t)))
        (if (and (%bare-identifier-p name)
                 (not (member name +py-reserved+ :test #'string=))
                 (not (and (plusp (length name)) (char= (char name 0) #\_))))
            (let ((doc (%py-doc-lines (%field schema "description") 2)))
              (push (if doc
                        (format nil "~a:" (%py-method-line name argument-type output-type))
                        (format nil "~a: ..." (%py-method-line name argument-type output-type)))
                    members)
              (dolist (line doc) (push line members))
              (incf statements))
            ;; Not reachable as `tools.name': exotic names and hard keywords are
            ;; not legal attributes, and the whole underscore family is routed
            ;; here under one rule, because the forms that break split three ways
            ;; and a per-form rule would have to enumerate them.
            (progn
              (push (format nil "~a# tools[~a](args: ~a) -> ~a"
                            (%py-pad 1) (json-stringify name) argument-type output-type)
                    members)
              (let ((description (%describe schema)))
                (when description
                  (push (format nil "~a#   ~a" (%py-pad 1) description) members)))))))
    (let* ((members (nreverse members))
           ;; Subscript entries are comments, not statements, so a class body of
           ;; only comments still needs `pass'.
           (body (format nil "~{~a~^~%~}"
                         (if (plusp statements)
                             members
                             (cons (format nil "~apass" (%py-pad 1)) members))))
           (imports (remove-if-not (lambda (symbol)
                                     (member symbol (py-render-state-typing state)
                                             :test #'string=))
                                   +py-typing-order+))
           (classes (reverse (py-render-state-classes state)))
           (class-block (if classes
                            (format nil "~{~a~^~%~%~}~%~%" classes)
                            ""))
           (declaration (format nil "from typing import ~{~a~^, ~}~%~%~
class ToolCallError(Exception):
    toolName: str~%~%~a~
class Tools(Protocol):
~a~%~%~
tools: Tools"
                                imports class-block body)))
      (format nil "~a~%~%```python~%~a~%```" +py-sdk-instructions+ declaration))))
