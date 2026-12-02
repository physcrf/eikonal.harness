;;;; json-schema.lisp --- the enforced raw JSON Schema subset
;;;;
;;;; One test per upstream `it' in `json-schema.spec.ts' that has a counterpart
;;;; here.  The cases that do not are named where they stood, with the reason:
;;;; they forge a prototype, reach into another JavaScript realm, decorate or
;;;; hole an array, install a throwing getter, or read own properties off a
;;;; prototype chain.  None of those shapes exists in this port's model.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; The subset
;;; ---------------------------------------------------------------------------

(test accepts-every-json-root-and-every-supported-node
  (dolist (schema (list (list "type" "string")
                        (list "type" "number")
                        (list "type" "integer")
                        (list "type" "boolean")
                        (list "type" "null")
                        (list "type" "array" "items" (list "type" "string"))
                        (list "type" "object"
                              "properties" (list "nested" (list "type" "object"
                                                                "properties" +empty-object+
                                                                "additionalProperties" nil)
                                                 "free" +empty-object+)
                              "required" (vector "nested")
                              "additionalProperties" t)
                        (list "oneOf" (vector (list "type" "string") (list "type" "number")))
                        (list "description" "any JSON" "title" "JSON"
                              "default" nil "examples" (vector 1 "x"))))
    (is (accepted-p schema) "~s was refused" schema)))

(test retains-an-object-root-guard-only-at-consumers-that-need-it
  (is (string= "object" (field (assert-object-json-schema (list "type" "object")) "type")))
  (dolist (schema (list +empty-object+
                        (list "type" "string")
                        (list "type" "array")
                        (list "oneOf" (vector (list "type" "string") (list "type" "null")))))
    (is (equal '("schema.type must be \"object\" (structured output is object-rooted)")
               (violations-of schema t)))))

(test rejects-non-schema-nodes-unknown-types-and-type-arrays
  (is (equal '("schema must be a schema object") (violations-of nil)))
  (is (equal '("schema must be a schema object") (violations-of #())))
  (is (equal '("schema must be a schema object") (violations-of "no")))
  (is (search "type must be one of" (first (violations-of (list "type" "tuple")))))
  (is (equal '("schema.type must be a single type string (type arrays are not supported)")
             (violations-of (list "type" (vector "string" "null"))))))

(test enforces-one-of-vocabulary-and-its-minimum-branch-count
  (is (equal '("schema.oneOf must be an array of at least two schemas")
             (violations-of (list "oneOf" #()))))
  (is (equal '("schema.oneOf must be an array of at least two schemas")
             (violations-of (list "oneOf" (vector +empty-object+)))))
  (is (equal '("schema.oneOf must be an array of at least two schemas")
             (violations-of (list "oneOf" "x"))))
  (is (equal '("schema cannot declare both type and oneOf")
             (violations-of (list "type" "string"
                                  "oneOf" (vector +empty-object+ +empty-object+)))))
  (is (equal '("schema.items is not supported beside oneOf")
             (violations-of (list "oneOf" (vector (list "type" "string") (list "type" "number"))
                                  "items" +empty-object+))))
  (is (search "schema.oneOf[1].type"
              (first (violations-of (list "oneOf" (vector (list "type" "string")
                                                          (list "type" "weird")))))))
  ;; The original also rejects a sparse array, an undecorated one that carries an
  ;; own property, one from an exotic subclass, and one whose prototype trap
  ;; throws.  A vector has no holes, cannot carry properties, and has no
  ;; prototype, so there is no shape to refuse.
  )

(test rejects-unknown-and-misplaced-keywords-without-accepted-then-ignored-behavior
  (dolist (keyword '("anyOf" "allOf" "not" "pattern" "minimum" "maxLength" "$ref"))
    (is (search (format nil "schema.~a is not a supported keyword" keyword)
                (first (violations-of (list "type" "object" keyword #()))))
        "~a was accepted" keyword))
  (is (equal '("schema.items is not supported on type \"object\"")
             (violations-of (list "type" "object" "items" +empty-object+))))
  (is (equal '("schema.properties is not supported on type \"array\"")
             (violations-of (list "type" "array" "properties" +empty-object+))))
  (is (equal '("schema.enum is not supported on type \"object\"")
             (violations-of (list "type" "object" "enum" (vector "x")))))
  (is (equal '("schema.const is not supported on type \"array\"")
             (violations-of (list "type" "array" "const" nil))))
  (is (equal '("schema.properties requires type or oneOf"
               "schema.required requires type or oneOf"
               "schema.additionalProperties requires type or oneOf"
               "schema.items requires type or oneOf"
               "schema.enum requires type or oneOf"
               "schema.const requires type or oneOf")
             (violations-of (list "properties" +empty-object+ "required" #()
                                  "additionalProperties" t "items" +empty-object+
                                  "enum" #() "const" nil)))))

(test reports-every-independent-schema-violation
  (is (= 3 (length (violations-of (list "type" "object"
                                        "pattern" "x"
                                        "properties" (list "a" (list "type" "weird")
                                                           "b" (list "type" "string"
                                                                     "minimum" 1))))))))

(test validates-object-properties-required-names-and-openness
  (is (equal '("schema.properties must be an object of schemas")
             (violations-of (list "type" "object" "properties" #()))))
  (is (equal '("schema.properties.a must be a schema object")
             (violations-of (list "type" "object" "properties" (list "a" "x")))))
  (is (equal '("schema.required must be an array of strings")
             (violations-of (list "type" "object" "required" "a"))))
  (is (equal '("schema.required must be an array of strings")
             (violations-of (list "type" "object" "required" (vector 1)))))
  (is (equal '("schema.required names \"missing\" which is not in properties")
             (violations-of (list "type" "object" "properties" +empty-object+
                                  "required" (vector "missing")))))
  (is (equal '("schema.additionalProperties must be a boolean")
             (violations-of (list "type" "object" "additionalProperties" "yes"))))
  ;; A stated entry holding NIL is JSON false here: the field is there, and what
  ;; it carries is not an object or a name list.
  (is (equal '("schema.properties must be an object of schemas")
             (violations-of (list "type" "object" "properties" nil))))
  (is (equal '("schema.properties must be an object of schemas"
               "schema.required names \"missing\" which is not in properties")
             (violations-of (list "type" "object" "properties" nil
                                  "required" (vector "missing"))))))

(test requires-type-correct-scalar-enum-and-const-values
  (dolist (schema (list (list "type" "string" "enum" (vector "a") "const" "a")
                        (list "type" "number" "enum" (vector 1.5) "const" 1.5)
                        (list "type" "integer" "enum" (vector 1) "const" 1)
                        (list "type" "boolean" "enum" (vector t) "const" t)
                        (list "type" "null" "enum" (vector 'null) "const" 'null)))
    (is (accepted-p schema) "~s was refused" schema))
  (is (equal '("schema.enum must be a non-empty array of string values")
             (violations-of (list "type" "string" "enum" #()))))
  (is (equal '("schema.enum must be a non-empty array of number values")
             (violations-of (list "type" "number" "enum" (vector "1")))))
  (is (equal '("schema.enum must be a non-empty array of integer values")
             (violations-of (list "type" "integer" "enum" (vector 1.5)))))
  (is (equal '("schema.enum must be a non-empty array of number values")
             (violations-of (list "type" "number" "enum" (vector +non-finite+)))))
  (is (equal '("schema.const must be a boolean value")
             (violations-of (list "type" "boolean" "const" 1))))
  (is (equal '("schema.enum must be a non-empty array of string values")
             (violations-of (list "type" "string" "enum" nil))))
  (is (equal '("schema.const must be one of schema.enum when both are declared")
             (violations-of (list "type" "string" "enum" (vector "a") "const" "b"))))
  ;; One inverted case.  The original refuses `-0' as a `const' because
  ;; `JSON.stringify(-0)' is "0" and so has no lossless spelling there; this
  ;; port's writer keeps the sign, so -0.0 is a number it writes and reads back.
  (is (accepted-p (list "type" "number" "const" -0.0))))

(test validates-annotation-types-and-lossless-json-payloads
  (is (equal '("schema.description must be a string")
             (violations-of (list "description" 1))))
  (is (equal '("schema.title must be a string")
             (violations-of (list "title" 1))))
  (dolist (entry (list (cons "default" #'car)
                       (cons "examples" (vector 1 (a-ratio)))
                       (cons "default" +non-finite+)
                       (cons "examples" (make-hash-table))
                       (cons "default" (a-cycle))))
    (is (equal (list (format nil "schema.~a annotation must be lossless JSON data" (car entry)))
               (violations-of (list (car entry) (cdr entry))))))
  ;; One inverted case: NIL is null here, and null is lossless JSON, so a
  ;; `default' of NIL is data rather than the original's `undefined'.
  (is (accepted-p (list "default" nil)))
  ;; The original also refuses a symbol-keyed payload.  A symbol key is how this
  ;; port spells a plist key, and it is visible, so the payload is data here.
  (is (accepted-p (list "default" (list :x t)))))

(test rejects-cyclic-exotic-schema-structure-but-permits-sibling-reuse
  (let* ((root (list "type" "object"))
         (properties (list "self" root)))
    (setf (cddr root) (list "properties" properties))
    (is (equal '("schema.properties.self is circular") (violations-of root))))
  (let ((leaf (list "type" "string")))
    (is (accepted-p (list "type" "object" "properties" (list "a" leaf "b" leaf)))))
  (is (equal '("schema.properties must be an object of schemas")
             (violations-of (list "type" "object" "properties" (make-hash-table)))))
  (is (equal '("schema.properties.at must be a schema object")
             (violations-of (list "type" "object" "properties" (list "at" #'car)))))
  ;; The original also refuses a record whose prototype is forged, one whose
  ;; keys are hidden, one carrying a symbol key, and one whose prototype or key
  ;; trap throws.  A plist has no prototype and no hidden entries, and a symbol
  ;; key is a key with its own spelling — the closest thing left is a node whose
  ;; key is not a string at all, which the record test refuses with the same
  ;; message the original gives those.
  (is (equal '("schema must be a schema object")
             (violations-of (list :type "string")))))

(test asserts-deeply-nested-raw-unions
  ;; The original's case is five thousand `oneOf' layers, which it walks without
  ;; the JavaScript call stack.  Here the walk recurses and the depth bound is
  ;; the control stack; five thousand frames are well inside it.
  (let ((schema (list "type" "string")))
    (dotimes (index 5000)
      (setf schema (list "oneOf" (vector schema (list "type" "null")))))
    (is (accepted-p schema))))

;; The original's `uses own-property semantics for required declarations' resists
;; a name that `Object.prototype' carries.  There is no prototype chain here, so
;; the case has nothing to say that the required-name case above does not.

;;; ---------------------------------------------------------------------------
;;; Validating a value
;;; ---------------------------------------------------------------------------

(test validates-scalar-array-object-and-null-roots
  (is (null (validate-json-schema-value (asserted (list "type" "string")) "x")))
  (is (null (validate-json-schema-value (asserted (list "type" "number")) 1.5)))
  (is (null (validate-json-schema-value (asserted (list "type" "integer")) 2)))
  (is (null (validate-json-schema-value (asserted (list "type" "boolean")) t)))
  (is (null (validate-json-schema-value (asserted (list "type" "boolean")) nil)))
  (is (null (validate-json-schema-value (asserted (list "type" "null")) 'null)))
  (is (null (validate-json-schema-value (asserted (list "type" "array"
                                                        "items" (list "type" "string")))
                                        (vector "x"))))
  (is (null (validate-json-schema-value (asserted (list "type" "object")) (list "x" 1)))))

(test rejects-wrong-scalar-types-and-lossy-numbers
  (is (equal '("\"value\" must be a string")
             (validate-json-schema-value (asserted (list "type" "string")) 1)))
  (is (equal '("\"value\" must be a number")
             (validate-json-schema-value (asserted (list "type" "number")) "1")))
  (is (equal '("\"value\" must be a finite JSON number")
             (validate-json-schema-value (asserted (list "type" "number")) +non-finite+)))
  (is (equal '("\"value\" must be an integer")
             (validate-json-schema-value (asserted (list "type" "integer")) 1.5)))
  (is (equal '("\"value\" must be a boolean")
             (validate-json-schema-value (asserted (list "type" "boolean")) "true")))
  (is (equal '("\"value\" must be null")
             (validate-json-schema-value (asserted (list "type" "null")) 0)))
  ;; One inverted case: -0.0 is a finite JSON number for this port.
  (is (null (validate-json-schema-value (asserted (list "type" "number")) -0.0))))

(test enforces-scalar-enum-and-const-together
  (let ((schema (asserted (list "type" "string" "enum" (vector "a" "b") "const" "a"))))
    (is (null (validate-json-schema-value schema "a")))
    (is (equal '("\"value\" must be one of [\"a\",\"b\"]")
               (validate-json-schema-value schema "c")))
    (is (equal '("\"value\" must be \"a\"")
               (validate-json-schema-value schema "b")))))

(test validates-object-requiredness-nested-values-and-raw-open-defaults
  (let ((open (asserted (list "type" "object"
                              "properties" (list "file" (list "type" "string")
                                                 "nested" (list "type" "object"
                                                                "properties" (list "line" (list "type" "integer"))
                                                                "required" (vector "line")
                                                                "additionalProperties" nil))
                              "required" (vector "file")))))
    (is (null (validate-json-schema-value open (list "file" "a" "extra" (vector 1)
                                                     "nested" (list "line" 2)))))
    (is (equal '("missing required property \"value.file\"")
               (validate-json-schema-value open (list "nested" (list "line" 1)))))
    (is (equal '("\"value.file\" must be a string"
                 "missing required property \"value.nested.line\"")
               (validate-json-schema-value open (list "file" 1 "nested" +empty-object+))))
    (is (equal '("\"value.nested.extra\" is not a declared property (additionalProperties: false)")
               (validate-json-schema-value open (list "file" "a" "nested" (list "line" 1 "extra" t)))))
    (is (equal '("\"value\" must be an object")
               (validate-json-schema-value open "x")))))

(test a-stated-property-holding-null-is-stated
  ;; The original's counterpart case is `{ x: undefined }': present, and not a
  ;; value, so it is missing for `required' and lossy for an object.  NIL is
  ;; null here and null is a value, so the same shape is a conforming argument —
  ;; which is what this case pins, with the lossy-object case moved to the
  ;; values that really have no JSON spelling.
  (is (null (validate-json-schema-value
             (asserted (list "type" "object" "properties" (list "x" +empty-object+)
                             "required" (vector "x")))
             (list "x" nil))))
  (is (equal '("\"value\" must be a lossless JSON object")
             (validate-json-schema-value (asserted (list "type" "object"))
                                         (list "x" #'car))))
  (is (equal '("\"value\" must be an object")
             (validate-json-schema-value (asserted (list "type" "object")) (make-hash-table)))))

;; The original's hostile-getter case returns a violation instead of throwing,
;; because one of its frames catches.  Nothing in a plist can throw on the way
;; in, so the containment has nothing to contain; the walked value that cannot
;; be read is a cycle, which the lossless check refuses.

(test validates-dense-arrays-per-index-and-rejects-lossy-arrays
  (let ((schema (asserted (list "type" "array" "items" (list "type" "integer")))))
    (is (null (validate-json-schema-value schema (vector 1 2))))
    (is (equal '("\"value[1]\" must be an integer")
               (validate-json-schema-value schema (vector 1 1.5))))
    (is (equal '("\"value\" must be an array")
               (validate-json-schema-value schema "x")))
    ;; The original's lossy array is a sparse one, whose holes its item walk
    ;; skips, so the only diagnostic left is the container's.  A vector cannot be
    ;; sparse; the shape that reports the same thing is an item-less schema over
    ;; a vector holding a value with no JSON spelling.
    (is (equal '("\"value\" must be a dense lossless JSON array")
               (validate-json-schema-value (asserted (list "type" "array")) (vector 1 #'car))))))

(test validates-exact-one-one-of-semantics-including-overlap
  (let ((disjoint (asserted (list "oneOf" (vector (list "type" "string") (list "type" "number"))))))
    (is (null (validate-json-schema-value disjoint "x")))
    (is (equal '("\"value\" must match exactly one oneOf branch (matched 0)")
               (validate-json-schema-value disjoint nil))))
  (let ((overlap (asserted (list "oneOf" (vector (list "type" "number") (list "type" "integer"))))))
    (is (equal '("\"value\" must match exactly one oneOf branch (matched 2)")
               (validate-json-schema-value overlap 1)))
    (is (null (validate-json-schema-value overlap 1.5)))))

(test validates-deeply-nested-exact-one-unions
  (let ((schema (list "type" "string")))
    (dotimes (index 5000)
      (setf schema (list "oneOf" (vector schema (list "type" "null")))))
    (assert-supported-json-schema schema)
    (is (null (validate-json-schema-value schema "leaf")))
    (is (equal '("\"value\" must match exactly one oneOf branch (matched 0)")
               (validate-json-schema-value schema 42)))))

(test an-unconstrained-schema-accepts-only-lossless-json-values
  (let ((any-json (asserted +empty-object+)))
    (dolist (value (list nil t 1 "x" (vector 1) (list "x" nil)))
      (is (null (validate-json-schema-value any-json value)) "~s was refused" value))
    (dolist (value (list #'car (make-hash-table) (a-ratio) +non-finite+ (a-cycle)))
      (is (equal '("\"value\" must be a lossless JSON value")
                 (validate-json-schema-value any-json value)) "~s was accepted" value))))

(test uses-own-properties-for-requiredness-recursion-and-closed-object-checks
  (is (equal '("missing required property \"value.toString\"")
             (validate-json-schema-value
              (asserted (list "type" "object"
                              "properties" (list "toString" (list "type" "string"))
                              "required" (vector "toString")))
              +empty-object+)))
  (is (equal '("\"value.toString\" is not a declared property (additionalProperties: false)")
             (validate-json-schema-value
              (asserted (list "type" "object" "additionalProperties" nil))
              (list "toString" 1))))
  (is (null (validate-json-schema-value
             (asserted (list "type" "object" "properties" (list "constructor" (list "type" "string"))))
             +empty-object+)))
  ;; The original also checks that a union inherited from a prototype is not
  ;; seen; there is no prototype here, and a stated-but-empty `properties' or
  ;; `required' reads as absent, which is the half of that case that survives.
  (is (null (validate-json-schema-value
             (list "type" "object" "properties" nil) +empty-object+)))
  (is (null (validate-json-schema-value
             (list "type" "object" "required" nil) +empty-object+))))

(test keeps-assert-never-as-a-forged-schema-backstop
  (is (signalled-with "tuple"
                      (lambda () (validate-json-schema-value (list "type" "tuple") 1)))))
