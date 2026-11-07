;;;; types.lisp --- the schema type set
;;;;
;;;; Every type is a constructor plus a resolver plus a formatter for its type
;;;; string.  The original defines all three in one loop over a key list; here
;;;; they are separate so that each type reads as what it does.
;;;;
;;;; Resolvers are the one place the port's shape shows plainly.  A JavaScript
;;;; object is a plist here and an array is a vector, so the object-shaped types
;;;; walk plists by pairs, and no type distinguishes an empty object from a
;;;; missing value, both being NIL.

(in-package #:schemastery)

;;; ---------------------------------------------------------------------------
;;; Construction
;;; ---------------------------------------------------------------------------

(defun make-typed-schema (type &rest fields)
  "Build a schema of TYPE from slot-name and value pairs.

OBJECT, DICT, ARRAY, TUPLE and BITSET also get the empty default the original
gives them.  That default is what makes an omitted value resolve to an empty
container instead of nothing, so it is not decoration."
  (let ((schema (apply #'make-schema :type type fields)))
    (when (member type '(:object :dict :array :tuple :bitset))
      (setf (schema-meta schema)
            (list :default (cond ((eq type :bitset) 0)
                                 ((member type '(:array :tuple)) #())
                                 (t '())))))
    schema))

(defun schema-any ()
  "Schema accepting anything."
  (make-typed-schema :any))

(defun schema-never ()
  "Schema accepting nothing but a defaulted omission."
  (make-typed-schema :never))

(defun schema-const (value)
  "Schema accepting exactly VALUE."
  (make-typed-schema :const :value value))

(defun schema-string ()
  "Schema accepting strings, with optional length and pattern constraints."
  (make-typed-schema :string))

(defun schema-number ()
  "Schema accepting numbers, with optional range and step constraints."
  (make-typed-schema :number))

(defun schema-natural ()
  "Schema accepting non-negative integers."
  (schema-min (schema-step (schema-number) 1) 0))

(defun schema-percent ()
  "Schema accepting a number in 0 to 1, marked as a slider."
  (schema-role (schema-max (schema-min (schema-step (schema-number) 0.01) 0) 1)
               "slider"))

(defun schema-boolean ()
  "Schema accepting booleans."
  (make-typed-schema :boolean))

(defun schema-function ()
  "Schema accepting functions."
  (make-typed-schema :function))

(defun schema-is (constructor)
  "Schema accepting values described by CONSTRUCTOR.

CONSTRUCTOR may be a class, a type specifier, or a class-name string, which is
the original's constructor-or-name pairing.  The name form walks the class
precedence list, so it also accepts a subclass of the named class."
  (make-typed-schema :is :constructor constructor))

(defun schema-bitset (bits)
  "Schema accepting a bit mask or a list of key names.

BITS maps each key to its bit.  Entries whose value is not a number are dropped
as the original drops them, since they could not be or-ed in anyway."
  (make-typed-schema :bitset
                     :bits (loop for (key value) on bits by #'cddr
                                 when (numberp value)
                                   append (list key value))))

(defun schema-array (inner)
  "Schema accepting a vector whose elements resolve through INNER."
  (make-typed-schema :array :inner (schema-from inner)))

(defun schema-dict (inner &optional skey)
  "Schema accepting a plist whose values resolve through INNER.

SKEY resolves the keys themselves and is what lets a dict rename the entries it
normalizes.  It defaults to a symbol check rather than the original's string
schema: a plist's keys are symbols, where a JavaScript object's keys are always
strings.  A caller who builds a dict with string keys passes their own SKEY."
  (make-typed-schema :dict
                     :inner (schema-from inner)
                     :skey (or skey (schema-is 'symbol))))

(defun schema-tuple (members)
  "Schema accepting a vector whose position N resolves through MEMBERS' Nth."
  (make-typed-schema :tuple :list (mapcar #'schema-from members)))

(defun schema-object (entries)
  "Schema accepting a plist whose declared keys resolve through ENTRIES.

ENTRIES is a plist of key to schema.  Its order is the order the type string
shows the properties in."
  (make-typed-schema
   :object
   :dict (cosmokit:value-map entries
                             (lambda (value key)
                               (declare (ignore key))
                               (schema-from value)))))

(defun schema-union (members)
  "Schema accepting a value that any member of MEMBERS accepts."
  (make-typed-schema :union :list (mapcar #'schema-from members)))

(defun schema-intersect (members)
  "Schema accepting a value every member of MEMBERS accepts."
  (make-typed-schema :intersect :list (mapcar #'schema-from members)))

(defun schema-transform (inner callback &optional preserve)
  "Schema resolving through INNER and then handing the result to CALLBACK.

PRESERVE decides whether the callback also sees the adapted input, which is what
keeps a transformed value from being written back over the original.  CALLBACK
takes one argument; the original declares a second options argument but never
passes it, and CL makes arity a hard contract, so one it is."
  (make-typed-schema :transform :inner (schema-from inner)
                               :callback callback :preserve preserve))

(defun schema-lazy (builder)
  "Schema whose inner schema is built the first time it is used.

This is how a recursive schema is written: BUILDER closes over the definition and
is called on demand.  The original also seeds a placeholder inner so that
serializing an untouched lazy schema works; here the serializer calls BUILDER
instead, which comes to the same thing."
  (make-typed-schema :lazy :builder builder))

(defun schema-regexp (&optional flag)
  "Schema normalizing a pattern string into a CL-PPCRE scanner.

The original yields and accepts a RegExp object.  A compiled scanner is the
counterpart with the same use, something you apply to a string, so a string is
compiled into one, with FLAG's `i` folded in.  The original's branch that accepts
an already-built RegExp has no counterpart: a scanner is a function, and nothing
tells it apart from any other function, so accepting functions would accept too
much."
  (schema-transform (schema-string)
                    (lambda (value) (cl-ppcre:create-scanner (pattern-text value flag)))
                    t))

(defun schema-array-buffer (&optional encoding)
  "Schema normalizing binary input to an octet vector.

ENCODING, either :HEX or :BASE64, also admits a string in that encoding, which is
how a config carries bytes as text.  The original additionally accepts a view
onto a buffer; a vector here is already the bytes themselves, so one branch
covers both of its first two."
  (let ((members
          (list (schema-is 'cosmokit:octet-vector)
                (schema-transform
                 (schema-any)
                 (lambda (value)
                   (if (cosmokit:binary-is-source value)
                       (cosmokit:binary-from-source value)
                       (validation-error
                        (format nil "expected binary source but got ~a" (render value)))))
                 t))))
    (when encoding
      (setf members
            (append members
                    (list (schema-transform
                           (schema-string)
                           (lambda (value)
                             (handler-case
                                 (if (eq encoding :base64)
                                     (cosmokit:binary-from-base64 value)
                                     (cosmokit:binary-from-hex value))
                               (error ()
                                 (validation-error
                                  (format nil "invalid ~(~a~) input ~a" encoding value)))))
                           t)))))
    (schema-union members)))

;;; ---------------------------------------------------------------------------
;;; Inference
;;; ---------------------------------------------------------------------------

(defun schema-from (source)
  "Coerce SOURCE into a schema.

A NIL becomes ANY, a string, number or boolean becomes a required constant, an
existing schema passes through, and anything callable or class-like becomes
either a built-in kind or an instance check.  Anything else is an error, there
being no schema to infer.

The original switches on the primitive constructors String, Number, Boolean and
Function.  Those are types rather than first-class constructors in CL, so the
matching goes by name: the symbols STRING, NUMBER, BOOLEAN and FUNCTION pick the
built-in kind, and every other symbol is read as a class name."
  (cond ((null source) (schema-any))
        ((typep source 'string) (schema-required (schema-const source)))
        ((typep source 'number) (schema-required (schema-const source)))
        ((typep source 'boolean) (schema-required (schema-const source)))
        ((schema-p source) source)
        ((and (symbolp source)
              (member (symbol-name source) '("STRING" "NUMBER" "BOOLEAN" "FUNCTION")
                      :test #'string-equal))
         (schema-required
          (cond ((string-equal (symbol-name source) "STRING") (schema-string))
                ((string-equal (symbol-name source) "NUMBER") (schema-number))
                ((string-equal (symbol-name source) "BOOLEAN") (schema-boolean))
                (t (schema-function)))))
        ((or (symbolp source) (typep source 'class) (typep source 'function))
         (schema-required (schema-is source)))
        (t (error 'schema-inference-error :source source))))

;;; ---------------------------------------------------------------------------
;;; Instance checks
;;; ---------------------------------------------------------------------------

(defun class-name-match-p (data name)
  "Return T when DATA's class or one of its ancestors is named NAME.

Walking the class precedence list is the counterpart of the original's walk up
the prototype chain.  A nullish DATA never matches, and neither does a NAME that
no ancestor carries."
  (when data
    (loop for class in (closer-mop:class-precedence-list (class-of data))
          thereis (let ((class-name (class-name class)))
                    (and class-name
                         (string-equal (symbol-name class-name) name))))))

(defun constructor-match-p (data constructor)
  "Return T when DATA is an instance that CONSTRUCTOR describes.

A class or type specifier answers through TYPEP.  A name walks the precedence
list.  A symbol that names no type falls back to that name walk rather than
signalling, so an unported class name reads as a mismatch."
  (cond ((stringp constructor) (class-name-match-p data constructor))
        ((typep constructor 'class) (typep data constructor))
        (t (handler-case (typep data constructor)
             (error () (class-name-match-p data (string constructor)))))))

(defun constructor-name (constructor)
  "CONSTRUCTOR as a message or a type string spells it.

A name form prints lowercased because a type string reads as a type expression,
where the original prints a class name; a symbol naming a class prints that
class's name, and a bare type specifier prints as the specifier."
  (cond ((stringp constructor) constructor)
        ((typep constructor 'class) (property-name (class-name constructor)))
        ((symbolp constructor)
         (let ((class (find-class constructor nil)))
           (if class
               (property-name (class-name class))
               (property-name constructor))))
        (t (princ-to-string constructor))))

;;; ---------------------------------------------------------------------------
;;; Numeric constraints
;;; ---------------------------------------------------------------------------

(defun check-within-range (data meta description options &optional skip-min)
  "Signal unless DATA sits between META's bounds.

DESCRIPTION names what is being measured, so a string length and a number report
the same way.  SKIP-MIN drops the lower bound, which an array whose elements have
a default does, the empty array being legal then.

The original substitutes infinity for an absent bound.  An absent bound cannot be
the one that failed, so the comparison is simply skipped here, which answers the
same for every input and leaves the messages naming only real bounds."
  (let ((max (getf meta :max))
        (min (getf meta :min)))
    (when (and max (> data max))
      (validation-error (format nil "expected ~a <= ~a but got ~a"
                                description max data)
                        (getf options :path)))
    (when (and min (not skip-min) (< data min))
      (validation-error (format nil "expected ~a >= ~a but got ~a"
                                description min data)
                        (getf options :path)))))

(defun decimal-fraction-p (number)
  "Return T when NUMBER prints with digits on both sides of a decimal point.

This is the original's test for taking the decimal path, a test against the
printed form rather than the value."
  (let* ((text (princ-to-string (abs number)))
         (point (position #\. text)))
    (and point
         (plusp point)
         (< (1+ point) (length text))
         (loop for index from 0 below (length text)
               always (or (= index point) (digit-char-p (char text index)))))))

(defun fraction-digits (number)
  "How many digits NUMBER prints after its decimal point."
  (let* ((text (princ-to-string (abs number)))
         (point (position #\. text)))
    (if point (- (length text) point 1) 0)))

(defun decimal-shift (number digits)
  "Shift NUMBER's decimal point DIGITS places right, over its printed digits.

Working on the printed form is what makes a step of 0.1 accept 0.3: 0.1 has no
exact binary value, so a plain remainder misjudges it.  Where the fraction has
more digits than DIGITS the original reassembles a malformed text and gets NaN
back; NIL stands in here, and the caller treats it the same way, as not a
multiple.

An exponent form or a ratio has no point to shift, so it takes the arithmetic
path, exactly as the original does for its exponent form."
  (let* ((text (princ-to-string number))
         (point (position #\. text)))
    (cond ((or (null point) (find #\e text)) (* number (expt 10 digits)))
          (t (let* ((integer (subseq text 0 point))
                    (fraction (subseq text (1+ point))))
               (when (<= (length fraction) digits)
                 (parse-integer
                  (concatenate 'string
                               integer
                               fraction
                               (make-string (- digits (length fraction))
                                            :initial-element #\0)))))))))

(defun multiple-of-p (data min step)
  "Return T when DATA sits a whole number of STEPs above MIN."
  (let ((step (abs step)))
    (if (decimal-fraction-p step)
        (let* ((digits (fraction-digits step))
               (shifted-data (decimal-shift data digits))
               (shifted-min (decimal-shift min digits))
               (shifted-step (decimal-shift step digits)))
          (and shifted-data shifted-min shifted-step
               (zerop (mod (- shifted-data shifted-min) shifted-step))))
        (zerop (mod (- data min) step)))))

;;; ---------------------------------------------------------------------------
;;; Patterns
;;; ---------------------------------------------------------------------------

(defun pattern-text (source flags)
  "SOURCE with FLAGS folded in, ready for CL-PPCRE.

FLAGS is a JavaScript flag string.  Only `i` has a counterpart, becoming
CL-PPCRE's case-insensitive modifier; `g`, `m`, `s`, `u` and `y` describe
matching loops or encoding and bear on nothing a single scan does."
  (if (and flags (find #\i flags))
      (concatenate 'string "(?i)" source)
      source))

(defun pattern-matches-p (data source flags)
  "Return T when DATA matches SOURCE under FLAGS.

An unparsable SOURCE signals, which is what the original's `new RegExp` does; the
caller's loose handling is what turns that into a default."
  (not (null (cl-ppcre:scan (pattern-text source flags) data))))

;;; ---------------------------------------------------------------------------
;;; Resolvers
;;; ---------------------------------------------------------------------------
;;; Each takes (data schema options strict) and returns (VALUES OUTPUT ADAPTED).
;;; Only TRANSFORM's callback ever reads ADAPTED; see SCHEMA-RESOLVE.

(defun resolve-any (data schema options strict)
  (declare (ignore schema options strict))
  (values data nil))

(defun resolve-never (data schema options strict)
  (declare (ignore schema strict))
  (validation-error (format nil "expected nullable but got ~a" (render data))
                    (getf options :path)))

(defun resolve-const (data schema options strict)
  (declare (ignore strict))
  (let ((value (schema-value schema)))
    (if (cosmokit:deep-equal data value)
        (values value nil)
        (validation-error (format nil "expected ~a but got ~a" (render value) (render data))
                          (getf options :path)))))

(defun resolve-string (data schema options strict)
  (declare (ignore strict))
  (unless (stringp data)
    (validation-error (format nil "expected string but got ~a" (render data))
                      (getf options :path)))
  (let* ((meta (schema-meta schema))
         (pattern (getf meta :pattern)))
    (when pattern
      (let ((source (getf pattern :source))
            (flags (getf pattern :flags)))
        (unless (pattern-matches-p data source flags)
          (validation-error
           (format nil "expect string to match regexp /~a/~a" source (or flags ""))
           (getf options :path)))))
    (check-within-range (length data) meta "string length" options)
    (values data nil)))

(defun resolve-number (data schema options strict)
  (declare (ignore strict))
  (unless (numberp data)
    (validation-error (format nil "expected number but got ~a" (render data))
                      (getf options :path)))
  (let* ((meta (schema-meta schema))
         (step (getf meta :step)))
    (check-within-range data meta "number" options)
    (when (and step (not (multiple-of-p data (or (getf meta :min) 0) step)))
      (validation-error (format nil "expected number multiple of ~a but got ~a" step data)
                        (getf options :path)))
    (values data nil)))

(defun resolve-boolean (data schema options strict)
  (declare (ignore schema strict))
  (if (typep data 'boolean)
      (values data nil)
      (validation-error (format nil "expected boolean but got ~a" (render data))
                        (getf options :path))))

(defun resolve-function (data schema options strict)
  (declare (ignore schema strict))
  (if (typep data 'function)
      (values data nil)
      (validation-error (format nil "expected function but got ~a" (render data))
                        (getf options :path))))

(defun resolve-is (data schema options strict)
  (declare (ignore strict))
  (let ((constructor (schema-constructor schema)))
    (if (constructor-match-p data constructor)
        (values data nil)
        (validation-error (format nil "expected ~a but got ~a"
                                  (constructor-name constructor) (render data))
                          (getf options :path)))))

(defun resolve-bitset (data schema options strict)
  (declare (ignore strict))
  (let ((bits (schema-bits schema))
        (value 0)
        (keys '()))
    (cond ((numberp data)
           (setf value data)
           (loop for (key bit) on bits by #'cddr
                 when (logtest data bit) do (push key keys))
           (setf keys (nreverse keys)))
          ((vectorp data)
           (setf keys (coerce data 'list))
           (dolist (key keys)
             (unless (symbolp key)
               (validation-error (format nil "expected string but got ~a" (render key))
                                 (getf options :path)))
             (let ((tail (member key bits :test #'equal)))
               (when tail
                 (setf value (logior value (second tail)))))))
          (t (validation-error (format nil "expected number or array but got ~a" (render data))
                               (getf options :path))))
    ;; A mask equal to the default carries no key information, so the original
    ;; returns it alone; anything else also reports the keys it names.
    (if (eql value (getf (schema-meta schema) :default))
        (values value nil)
        (values value (coerce keys 'vector)))))

(defun resolve-array (data schema options strict)
  (declare (ignore strict))
  (unless (vectorp data)
    (validation-error (format nil "expected array but got ~a" (render data))
                      (getf options :path)))
  (let ((inner (schema-inner schema)))
    ;; An element with a default makes the empty array legal, so the lower bound
    ;; does not apply then.
    (check-within-range (length data) (schema-meta schema) "array length" options
                        (not (cosmokit:is-nullable (getf (schema-meta inner) :default))))
    ;; The result is a vector, so an empty array stays distinguishable from the
    ;; NIL that a missing value is.
    (values (coerce (loop for index from 0 below (length data)
                          collect (schema-property data index inner options))
                    'vector)
            nil)))

(defun resolve-dict (data schema options strict)
  ;; NIL is the empty plist, so a missing value that fell back to this type's
  ;; empty-object default arrives as NIL and has to be read as one.  A JSON
  ;; reader may instead mint an explicit marker for `{}' to keep it apart from
  ;; the NIL that also spells false; COSMOKIT's protocol names both.
  (when (cosmokit:empty-object-p data)
    (setf data nil))
  (unless (or (null data) (cosmokit:is-plain-object data))
    (validation-error (format nil "expected object but got ~a" (render data))
                      (getf options :path)))
  (let ((inner (schema-inner schema))
        (skey (schema-sk schema))
        (entries '()))
    (loop for (key) on data by #'cddr
          do (let ((resolved-key
                     (handler-case (schema-resolve key skey options)
                       (error (condition)
                         ;; A key that will not resolve drops its entry when
                         ;; strict, and is fatal otherwise.
                         (if strict nil (error condition))))))
               (when resolved-key
                 ;; PREPENDED and reversed at the end, so the spine is consed
                 ;; once per entry rather than copied once per entry.
                 (setf entries
                       (list* (schema-property data key inner options)
                              resolved-key
                              entries)))))
    (values (nreverse entries) nil)))

(defun resolve-tuple (data schema options strict)
  (unless (vectorp data)
    (validation-error (format nil "expected array but got ~a" (render data))
                      (getf options :path)))
  (let* ((members (schema-list schema))
         (result (loop for inner in members
                       for index from 0
                       collect (schema-property data index inner options))))
    ;; Members beyond the declared positions pass through unless strict, which
    ;; is what lets a tuple tolerate a longer array.  They are collected apart
    ;; from the declared members, which are already in order, so the one reverse
    ;; cannot reach them.
    (unless strict
      (let ((extra '()))
        ;; PREPENDED and reversed at the end, so the spine is consed once per
        ;; extra element rather than copied once per extra element.
        (loop for index from (length members) below (length data)
              do (push (aref data index) extra))
        (setf result (nconc result (nreverse extra)))))
    (values (coerce result 'vector) nil)))

(defun merge-plists (result data)
  "Return RESULT with the entries of DATA it does not already carry."
  (let ((merged (copy-list result))
        (extra '()))
    (loop for (key value) on data by #'cddr
          ;; Both lists are consulted, so a key DATA repeats is kept once, as it
          ;; was when the entries were appended onto the growing result.
          unless (or (member key merged :test #'equal)
                     (member key extra :test #'equal))
            do (setf extra (list* value key extra)))
    (nconc merged (nreverse extra))))

(defun js-type (value)
  "The `typeof` VALUE would have, which the intersect branch compares.

Deliberately coarse: two vectors share a type and so do two plists, whereas CL's
TYPE-OF would split a three-character string from a four-character one and
answer a question the original never asked."
  (cond ((null value) :null)
        ((consp value) :object)
        ((vectorp value) (if (stringp value) :string :object))
        ((numberp value) :number)
        ((typep value 'boolean) :boolean)
        ((typep value 'function) :function)
        ((symbolp value) :symbol)
        (t :object)))

(defun resolve-object (data schema options strict)
  ;; See RESOLVE-DICT: the empty object is NIL, and an explicit marker is the
  ;; same value.
  (when (cosmokit:empty-object-p data)
    (setf data nil))
  (unless (or (null data) (cosmokit:is-plain-object data))
    (validation-error (format nil "expected object but got ~a" (render data))
                      (getf options :path)))
  (let ((declared (schema-dict-entries schema))
        (entries '()))
    (loop for (key inner) on declared by #'cddr
          do (let ((value (schema-property data key inner options)))
               ;; An entry the schema declares but the data lacks is dropped
               ;; unless it resolved to something, which is how an omitted
               ;; property stays omitted rather than becoming NIL in the output.
               (when (or (not (cosmokit:is-nullable value))
                         ;; Presence, asked of the container by the same walk the
                         ;; resolver used: MEMBER here would also match a value
                         ;; equal to KEY.
                         (%entry-present-p data key))
                 (setf entries (list* value key entries)))))
    (unless strict
      (loop for (key value) on data by #'cddr
            unless (member key declared :test #'equal)
              do (setf entries (list* value key entries))))
    ;; Both walks prepend, so the reversal happens once, after the second one.
    (values (nreverse entries) nil)))

(defun resolve-union (data schema options strict)
  "Try each member in turn, reporting the union's type string when all fail.

The original gathers the individual failures and then never mentions them in the
message, so nothing gathers them here.  It catches every failure rather than only
validation ones; so does this."
  (dolist (inner (schema-list schema))
    (handler-case
        (return-from resolve-union (schema-resolve data inner options strict))
      (error () nil)))
  (validation-error (format nil "expected ~a but got ~a"
                            (schema-to-string schema) (render-data data))
                    (getf options :path)))

(defun resolve-intersect (data schema options strict)
  (let ((members (schema-list schema)))
    (when (null members)
      (return-from resolve-intersect (values data nil)))
    (let ((result nil)
          (assigned nil))
      (dolist (inner members)
        ;; Every member sees strict, so an object member does not merge the
        ;; input's extra keys into what the intersect is building.
        (let ((value (schema-resolve data inner options t)))
          (unless (cosmokit:is-nullable value)
            (cond ((not assigned)
                   (setf result value assigned t))
                  ((not (eq (js-type result) (js-type value)))
                   (validation-error
                    (format nil "expected ~a but got ~a"
                            (schema-to-string schema) (render-data data))
                    (getf options :path)))
                  ((and (consp result) (consp value))
                   (setf result (merge-plists result value)))
                  ((not (cosmokit:deep-equal result value))
                   (validation-error
                    (format nil "expected ~a but got ~a"
                            (schema-to-string schema) (render-data data))
                    (getf options :path)))))))
      (when (and (not strict) (cosmokit:is-plain-object data))
        (setf result (merge-plists result data)))
      (values result nil))))

(defun resolve-transform (data schema options strict)
  (declare (ignore strict))
  (let ((callback (schema-callback schema)))
    ;; The inner always sees strict, so it hands over the value itself rather
    ;; than a copy merged with the surrounding input.
    (multiple-value-bind (result adapted) (schema-resolve data (schema-inner schema) options t)
      (if (schema-preserve schema)
          (values (funcall callback result) nil)
          ;; Without PRESERVE the callback also sees the adapted input, whose
          ;; only purpose upstream is to be written back over the original.
          (values (funcall callback result)
                  (funcall callback (if adapted adapted data)))))))

(defun resolve-lazy (data schema options strict)
  ;; Building the inner on first use is what makes a recursive schema possible;
  ;; the builder closes over the definition, which does not exist yet.
  (unless (schema-p (schema-inner schema))
    (let ((inner (funcall (schema-builder schema))))
      (setf (schema-inner schema) inner)
      (setf (schema-meta inner) (meta-merge (schema-meta schema) (schema-meta inner)))))
  (schema-resolve data (schema-inner schema) options strict))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-type (type resolver formatter)
  "Register RESOLVER and FORMATTER for TYPE."
  (schema-extend type resolver)
  (setf (gethash type *formatters*) formatter))

(defun format-any (schema inline)
  (declare (ignore schema inline))
  "any")

(defun format-never (schema inline)
  (declare (ignore schema inline))
  "never")

(defun format-const (schema inline)
  (declare (ignore inline))
  (let ((value (schema-value schema)))
    (if (stringp value) (format nil "~s" value) (render value))))

(defun format-is (schema inline)
  (declare (ignore inline))
  (constructor-name (schema-constructor schema)))

(defun format-array (schema inline)
  (declare (ignore inline))
  (format nil "~a[]" (schema-to-string (schema-inner schema) t)))

(defun format-dict (schema inline)
  (declare (ignore inline))
  (format nil "{ [key: ~a]: ~a }"
          (schema-to-string (schema-sk schema))
          (schema-to-string (schema-inner schema))))

(defun format-tuple (schema inline)
  (declare (ignore inline))
  (format nil "[~{~a~^, ~}]"
          (mapcar #'schema-to-string (schema-list schema))))

(defun format-object (schema inline)
  (declare (ignore inline))
  (let ((entries (schema-dict-entries schema)))
    (if (null entries)
        "{}"
        (format nil "{ ~{~a~^, ~} }"
                (loop for (key inner) on entries by #'cddr
                      collect (format nil "~a~:[?~;~]: ~a"
                                      (property-name key)
                                      (getf (schema-meta inner) :required)
                                      (schema-to-string inner)))))))

(defun format-union (schema inline)
  (let ((text (format nil "~{~a~^ | ~}"
                      (mapcar #'schema-to-string (schema-list schema)))))
    (if inline (format nil "(~a)" text) text)))

(defun format-intersect (schema inline)
  (declare (ignore inline))
  (format nil "~{~a~^ & ~}"
          (mapcar (lambda (inner) (schema-to-string inner t))
                  (schema-list schema))))

(defun format-transform (schema inline)
  (schema-to-string (schema-inner schema) inline))

(defun register-built-in-types ()
  "Install the type set.

The original registers each type where it defines the constructor, so the two
stay together.  Ordering them here keeps the registration visible in one place,
and keeps the constructors free of side effects on load."
  (register-type :any #'resolve-any #'format-any)
  (register-type :never #'resolve-never #'format-never)
  (register-type :const #'resolve-const #'format-const)
  (register-type :string #'resolve-string (constantly "string"))
  (register-type :number #'resolve-number (constantly "number"))
  (register-type :boolean #'resolve-boolean (constantly "boolean"))
  (register-type :function #'resolve-function (constantly "function"))
  (register-type :bitset #'resolve-bitset (constantly "bitset"))
  (register-type :is #'resolve-is #'format-is)
  (register-type :array #'resolve-array #'format-array)
  (register-type :dict #'resolve-dict #'format-dict)
  (register-type :tuple #'resolve-tuple #'format-tuple)
  (register-type :object #'resolve-object #'format-object)
  (register-type :union #'resolve-union #'format-union)
  (register-type :intersect #'resolve-intersect #'format-intersect)
  (register-type :transform #'resolve-transform #'format-transform)
  (register-type :lazy #'resolve-lazy nil))

(register-built-in-types)
