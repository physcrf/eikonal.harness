;;;; properties.lisp --- the schema DSL's property tests
;;;;
;;;; Port of `properties.spec.ts'.  The upstream file states two composition
;;;; properties between the schema DSL and the runtime validator —
;;;; `parameterSchemaSpecToJsonSchema` must agree with the specification at every
;;;; level about `required', and arguments GENERATED to satisfy a specification
;;;; must pass `validateArgs` — plus four totality properties that no generated
;;;; input may break.
;;;;
;;;; The port has no property-testing framework, so the generator is written here.
;;;; What fast-check buys that this does not is SHRINKING: a failing case reports
;;;; the smallest input that still fails.  The substitute is determinism — one
;;;; linear congruential source per iteration, seeded from a constant plus the
;;;; iteration number — so a failure names the iteration and the exact seed to
;;;; reproduce it from, which is the diagnostic a shrinker exists to produce.
;;;;
;;;; Two shapes differ from the original because this port's model differs:
;;;;
;;;;   A JSON boolean is T or :FALSE
;;;;     `fc.boolean()' answers `true' or `false'; NIL is NULL here, which is a
;;;;     legal `null' and an illegal `boolean', so the generated boolean is drawn
;;;;     from the port's own two.
;;;;
;;;;   A negative zero is admitted, so it is not filtered
;;;;     The original's number generator excludes `-0' because `JSON.stringify'
;;;;     writes it as `0'.  The port's writer keeps the sign and its reader keeps
;;;;     it too, so `-0.0' is lossless here and the filter would only remove legal
;;;;     values — the schema layer records that deviation in its own right.

(in-package #:dsh.core.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; The deterministic source
;;; ---------------------------------------------------------------------------

(defparameter +property-seed+ 20260924
  "The seed every case's first iteration starts from.

A constant rather than a clock, so the same suite run in CI and on a laptop
explores the same inputs; an iteration that fails is reproduced by running the
case with this number plus that iteration.")

(defparameter +property-runs+ 200
  "How many inputs each property is checked against.

The original's framework defaults to a hundred; a deterministic source makes more
iterations strictly better, since nothing depends on luck.")

(defstruct (random-source (:constructor make-random-source (state)))
  "One deterministic source of choices, and the state that makes it reproducible.

The recurrence is Knuth's MMIX linear congruential generator: cheap, exactly
specified, and — unlike a `random-state' — printable and reconstructible from the
seed a failure reports."
  (state 0 :type (unsigned-byte 64)))

(defun source-next (source)
  "SOURCE's next 64-bit value, which also advances it."
  (let ((next (logand (+ (* 6364136223846793005 (random-source-state source))
                         1442695040888963407)
                      #xFFFFFFFFFFFFFFFF)))
    (setf (random-source-state source) next)
    next))

(defun source-below (source bound)
  "A value in `[0, BOUND)' from SOURCE."
  (mod (source-next source) bound))

(defun source-pick (source sequence)
  "One element of SEQUENCE, chosen by SOURCE."
  (elt sequence (source-below source (length sequence))))

(defun source-boolean (source)
  "One of the port's two JSON booleans."
  (if (zerop (source-below source 2)) t :false))

(defun source-name (source &optional (max-length 6))
  "A non-empty lowercase name of at most MAX-LENGTH characters."
  (let ((length (1+ (source-below source max-length))))
    (coerce (loop repeat length collect (code-char (+ (char-code #\a) (source-below source 26))))
            'string)))

(defun source-required (source)
  "The `required' marker, present or absent — never the refused `required: false'."
  (when (zerop (source-below source 2)) t))

;;; ---------------------------------------------------------------------------
;;; Specifications
;;; ---------------------------------------------------------------------------
;;; A specification is the author-facing vocabulary: a plist keyed by property
;;; name whose values are property specs, themselves plists keyed by the DSL's own
;;; keywords.  An empty map is `+EMPTY-OBJECT+', because an empty plist is NIL and
;;; NIL is what this port spells null with.

(defun spec-entries (spec)
  "SPEC's `(NAME . PROP)' entries, in the order it states them."
  (if (eq spec +empty-object+)
      '()
      (loop for (name value) on spec by #'cddr collect (cons name value))))

(defun without-required (prop)
  "PROP without its `required' marker.

Only a parameter-map property may carry the marker, so a property nested as an
array's item has to lose it — which is what the original's destructuring does."
  (loop for (key value) on prop by #'cddr
        unless (equal key "required")
          append (list key value)))

(defun source-enum (source)
  "One `enum' member list: one to three unique non-empty strings."
  (let ((seen '()))
    (loop repeat (1+ (source-below source 3))
          for candidate = (loop for name = (source-name source 3)
                                unless (member name seen :test #'equal) return name)
          do (push candidate seen))
    (coerce (nreverse seen) 'vector)))

(defun source-leaf-prop (source)
  "One leaf property spec: the shapes the original's `leafPropArb' generates."
  (append
   (case (source-below source 9)
     (0 (list "type" "string"))
     (1 (list "type" "number"))
     (2 (list "type" "integer"))
     (3 (list "type" "boolean"))
     (4 (list "type" "null"))
     (5 (list "type" "json"))
     (6 (list "type" "string" "enum" (source-enum source)))
     (7 (list "type" "string" "const" (source-name source 8)))
     (t (list "oneOf" (vector (list "type" "string") (list "type" "null")))))
   (let ((required (source-required source)))
     (when required (list "required" required)))))

(defun source-prop (source depth)
  "One property spec, up to DEPTH levels of nesting.

The leaf is three times as likely as either container, as the original's weights
say: a generator that nests as often as it does not spends its iterations in the
deep shapes and stops exercising the flat ones."
  (case (source-below source 5)
    ((0 1 2) (source-leaf-prop source))
    (3 (let ((required (source-required source)))
         (append (list "type" "object"
                       "additionalProperties" (source-boolean source)
                       "properties" (source-spec source (1- depth)))
                 (when required (list "required" required)))))
    (t (let ((required (source-required source)))
         (append (list "type" "array"
                       "items" (without-required (source-prop source (1- depth))))
                 (when required (list "required" required)))))))

(defun source-spec (source depth)
  "One parameter schema specification: up to four named properties.

The names are collected on the side rather than asked of the plist, because two
equal strings are not EQL and a MEMBER scan of a plist would also see the VALUES —
one of which is a `const' string that a generated name could collide with."
  (let ((properties '())
        (names '()))
    (loop repeat (source-below source 5)
          for name = (source-name source)
          unless (member name names :test #'equal)
            do (push name names)
               (setf properties (put properties name (source-prop source depth))))
    (if (null properties) +empty-object+ properties)))

;;; ---------------------------------------------------------------------------
;;; Values
;;; ---------------------------------------------------------------------------

(defparameter +json-corpus+
  (list nil t :false "" "text" 0 7 -3 -0.0 (vector) (vector 1 "two")
        (list "nested" t) (vector (list "deep" (vector 1 2))))
  "Values the `json' node accepts, which is every lossless JSON value.

`-0.0' is in the list on purpose: see the file header for why this port admits it
where the original filters it out.")

(defparameter +non-objects+
  (list "text" 7 t :keyword (vector 1 "two") 1/2 (lambda () nil))
  "Top-level values that are not JSON objects, for the rejection property.

`+EMPTY-OBJECT+' is deliberately absent: it IS an object, and the property would be
false of it.")

(defparameter +anything+
  (append (list :message (list "a" 1) (vector) (make-hash-table)
                sb-ext:single-float-positive-infinity #'car)
          +json-corpus+)
  "Inputs `validate-args' must survive, including values with no JSON spelling.

The original generates from `fc.anything()'; a fixed corpus with the same reach —
strings, numbers, a ratio, a function, a hash table, an infinity, containers — is
what makes the totality property checkable without a generator for every shape.")

(defun source-number (source)
  "A finite JSON number, integers and fractions alike."
  (case (source-below source 3)
    (0 (source-below source 1000))
    (1 (- (source-below source 1000)))
    (t (+ 0.5 (source-below source 100)))))

(defun source-value-for (source prop)
  "A value that satisfies PROP, generated from SOURCE.

The composition this exists for is the last property: every value answered here
must pass the runtime validator for the same specification, so the two sides of the
DSL/validator seam are checked against each other rather than separately."
  (cond
    ((stated-p prop "oneOf") (source-value-for source (source-pick source (field prop "oneOf"))))
    ((stated-p prop "const") (field prop "const"))
    (t (let ((type (field prop "type")))
         (cond
           ((equal type "string")
            (if (stated-p prop "enum")
                (source-pick source (field prop "enum"))
                (source-name source)))
           ((equal type "number") (source-number source))
           ((equal type "integer") (source-below source 1000))
           ((equal type "boolean") (source-boolean source))
           ((equal type "null") nil)
           ((equal type "object") (source-valid-args source (field prop "properties")))
           ((equal type "array")
            (if (stated-p prop "items")
                (coerce (loop repeat (source-below source 4)
                              collect (source-value-for source (field prop "items")))
                        'vector)
                (vector)))
           ((equal type "json") (source-pick source +json-corpus+))
           (t (error "the generator produced an unsupported property: ~s" prop)))))))

(defun source-valid-args (source spec)
  "Arguments satisfying every REQUIRED key of SPEC, optional keys included at random.

An answer with nothing in it is `+EMPTY-OBJECT+' rather than NIL, because an empty
plist IS NIL and NIL is what null is spelled with — which is not an object, and the
property this feeds would fail on its own empty case."
  (let ((args '()))
    (dolist (entry (spec-entries spec) (if (null args) +empty-object+ args))
      (when (or (eq t (field (cdr entry) "required"))
                (zerop (source-below source 2)))
        (setf args (put args (car entry) (source-value-for source (cdr entry))))))))

;;; ---------------------------------------------------------------------------
;;; Reading a result back
;;; ---------------------------------------------------------------------------

(defun required-names (spec)
  "The names SPEC marks `required: true', in declaration order."
  (loop for (name . prop) in (spec-entries spec)
        when (eq t (field prop "required"))
          collect name))

(defun same-names (left right)
  "Whether two name lists hold the same names, order disregarded.

`required' is a SET in the schema and a declaration order in the specification, so
the comparison is the one the original makes with `new Set(...)'."
  (and (null (set-difference left right :test #'equal))
       (null (set-difference right left :test #'equal))))

(defun required-agrees-at-every-level (spec compiled)
  "Whether COMPILED states exactly SPEC's required names, at every nested object."
  (and (same-names (coerce (or (field compiled "required") (vector)) 'list)
                   (required-names spec))
       (loop for (name . prop) in (spec-entries spec)
             always (if (and (equal "object" (field prop "type"))
                             (stated-p prop "properties"))
                        (required-agrees-at-every-level
                         (field prop "properties")
                         (field (field compiled "properties") name))
                        t))))

(defun without-name (args name)
  "ARGS without the property NAME, still an object.

An answer with nothing left is `+EMPTY-OBJECT+', because the original builds `{}'
here and an empty plist is NIL — which is null, a different value that earns a
different verdict (`must be an object' rather than `missing required property')."
  (let ((kept (loop for (key value) on args by #'cddr
                    unless (equal key name) append (list key value))))
    (if (null kept) +empty-object+ kept)))

(defun source-spec-with-required (source depth)
  "One specification that declares at least one required top-level property."
  (loop repeat 64
        for spec = (source-spec source depth)
        when (required-names spec) return spec
        finally (error "the generator produced no required property in 64 tries")))

;;; ---------------------------------------------------------------------------
;;; The properties
;;; ---------------------------------------------------------------------------

(test json-schema-required-equals-the-required-keys-at-every-level
  (dotimes (iteration +property-runs+)
    (let* ((source (make-random-source (+ +property-seed+ iteration)))
           (spec (source-spec source 2)))
      (is (required-agrees-at-every-level spec (parameter-schema-spec-to-json-schema spec))
          "iteration ~d produced ~s" iteration spec))))

(test conversion-is-total-for-any-specification
  (dotimes (iteration +property-runs+)
    (let* ((source (make-random-source (+ +property-seed+ iteration)))
           (spec (source-spec source 3)))
      (is (not (signals-p (lambda () (parameter-schema-spec-to-json-schema spec))))
          "iteration ~d produced ~s" iteration spec))))

(test argument-validation-is-total-for-any-specification-and-any-input
  (dotimes (iteration +property-runs+)
    (let* ((source (make-random-source (+ +property-seed+ iteration)))
           (spec (source-spec source 2))
           (input (source-pick source +anything+)))
      (is (not (signals-p (lambda () (validate-args spec input))))
          "iteration ~d produced ~s against ~s" iteration spec input))))

(test arguments-that-satisfy-a-specification-always-pass-the-validator
  (dotimes (iteration +property-runs+)
    (let* ((source (make-random-source (+ +property-seed+ iteration)))
           (spec (source-spec source 2))
           (args (source-valid-args source spec)))
      (is (null (validate-args spec args))
          "iteration ~d produced ~s against arguments ~s, reported ~s"
          iteration spec args (validate-args spec args)))))

(test dropping-a-required-key-is-always-rejected
  (dotimes (iteration +property-runs+)
    (let* ((source (make-random-source (+ +property-seed+ iteration)))
           (spec (source-spec-with-required source 1))
           (args (source-valid-args source spec))
           (victim (first (required-names spec)))
           (broken (without-name args victim))
           (violations (validate-args spec broken)))
      (is (some (lambda (violation) (contains (format nil "\"~a\"" victim) violation))
                violations)
          "iteration ~d dropped ~s from ~s and reported ~s"
          iteration victim spec violations))))

(test a-non-object-top-level-is-always-rejected
  (dotimes (iteration +property-runs+)
    (let* ((source (make-random-source (+ +property-seed+ iteration)))
           (spec (source-spec source 1))
           (input (source-pick source +non-objects+)))
      (is (plusp (length (validate-args spec input)))
          "iteration ~d accepted ~s for ~s" iteration input spec))))