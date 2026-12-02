;;;; schema.lisp --- the author-facing schema DSL
;;;;
;;;; One test per upstream `it' in `schema.spec.ts' that has a counterpart here.
;;;; The four type-level cases are not portable — `expectTypeOf' and
;;;; `@ts-expect-error' assert what TypeScript infers from a schema literal, and
;;;; this port has no compile-time inference over one — and the cases that forge
;;;; a prototype, hide a key, or decorate an array are named where they stood.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

(test compiles-every-value-root-and-the-author-only-json-node
  (is (same (list "type" "string" "enum" (vector "a" "b") "const" "a")
            (value-schema-spec-to-json-schema
             (list "type" "string" "enum" (vector "a" "b") "const" "a"))))
  (is (same (list "type" "number")
            (value-schema-spec-to-json-schema (list "type" "number"))))
  (is (same (list "type" "integer")
            (value-schema-spec-to-json-schema (list "type" "integer"))))
  (is (same (list "type" "boolean")
            (value-schema-spec-to-json-schema (list "type" "boolean"))))
  (is (same (list "type" "null")
            (value-schema-spec-to-json-schema (list "type" "null"))))
  ;; The author-only `json' node compiles to the annotation-only schema, which is
  ;; this subset's spelling of unconstrained JSON — the empty object when it
  ;; carries no annotation.
  (is (same (list "type" "array" "items" +empty-object+)
            (value-schema-spec-to-json-schema
             (list "type" "array" "items" (list "type" "json")))))
  (is (same (list "type" "object" "additionalProperties" nil "properties" +empty-object+)
            (value-schema-spec-to-json-schema
             (list "type" "object" "additionalProperties" nil "properties" +empty-object+))))
  (is (same (list "description" "anything" "title" "Any JSON" "default" nil
                  "examples" (vector (list "nested" t)))
            (value-schema-spec-to-json-schema
             (list "type" "json" "description" "anything" "title" "Any JSON"
                   "default" nil "examples" (vector (list "nested" t))))))
  (is (same (list "oneOf" (vector (list "type" "string") (list "type" "null")))
            (value-schema-spec-to-json-schema
             (list "oneOf" (vector (list "type" "string") (list "type" "null")))))))

(test keeps-the-implicit-parameter-root-open-while-preserving-explicit-object-openness
  (is (same (list "type" "object"
                  "properties" (list "closed" (list "type" "object"
                                                    "additionalProperties" nil
                                                    "properties" (list "id" (list "type" "integer"))
                                                    "required" (vector "id"))
                               "open" (list "type" "object" "additionalProperties" t))
                  "required" (vector "closed"))
            (parameter-schema-spec-to-json-schema
             (list "closed" (list "type" "object"
                                  "additionalProperties" nil
                                  "required" t
                                  "properties" (list "id" (list "type" "integer" "required" t)))
                   "open" (list "type" "object" "additionalProperties" t))))))

(test rejects-runtime-forged-author-forms-rather-than-compiling-them-lossily
  (dolist (spec (list (list "type" "object")
                      (list "oneOf" (vector (list "type" "string")))
                      (list "type" "number" "enum" (vector "1"))
                      (list "type" "string" "enum" (vector "a") "const" "b")
                      (list "type" "integer" "const" 1.5)
                      ;; The original's case is `default: undefined', which this
                      ;; port has no value for; a value with no JSON spelling is
                      ;; the same mistake.
                      (list "type" "json" "default" #'car)
                      (list "type" "array" "items" (list "type" "string" "required" t))
                      (list "type" "array" "items" 42)
                      (list "type" "string" "extra" t)
                      (list "type" "string" "oneOf" (vector (list "type" "string")
                                                            (list "type" "null")))
                      (list "oneOf" "not-an-array")
                      (list "type" "string" "enum" "a")
                      +empty-object+
                      nil))
    (is (signals-p (lambda () (value-schema-spec-to-json-schema spec)))
        "~s was accepted" spec))
  (is (signals-p (lambda () (parameter-schema-spec-to-json-schema
                             (list "value" (list "type" "string" "required" nil))))))
  (is (signals-p (lambda () (parameter-schema-spec-to-json-schema nil))))
  (is (signals-p (lambda () (parameter-schema-spec-to-json-schema (list "bad" 42)))))
  ;; The original's symbol-keyed parameter map: a plist key that is not a string
  ;; is not a parameter name, so the map is not an object of value schemas.
  (is (signals-p (lambda () (parameter-schema-spec-to-json-schema
                             (list :hidden (list "type" "number"))))))
  ;; The original's hidden-key case hides a key behind a non-enumerable
  ;; property; the closest shape here is an array that is not a plain one —
  ;; the original's decorated-array case, refused for the same reason.
  (is (signals-p (lambda () (value-schema-spec-to-json-schema
                             (list "type" "string"
                                   "enum" (make-array 1 :element-type 'character
                                                        :initial-contents "a"))))))
  ;; The original also rejects a sparse `oneOf'.  A vector has no holes, so
  ;; there is no shape to refuse.
  )

(test rejects-cyclic-author-schemas
  (let ((schema (list "type" "array")))
    (setf (cddr schema) (list "items" schema))
    (is (signalled-with "circular" (lambda () (value-schema-spec-to-json-schema schema)))))
  (let ((properties (list "self" nil)))
    (setf (cadr properties)
          (list "type" "object" "additionalProperties" t "properties" properties))
    (is (signalled-with "circular"
                        (lambda () (parameter-schema-spec-to-json-schema properties))))))

(test compiles-deeply-nested-author-unions
  ;; The original's case is five thousand `oneOf' layers, compiled without the
  ;; JavaScript call stack; here the compiler recurses and the depth bound is the
  ;; control stack.  The case walks the result to count the layers, which is the
  ;; half that says the whole chain survived.
  (let ((spec (list "type" "string")))
    (dotimes (index 5000)
      (setf spec (list "oneOf" (vector spec (list "type" "null")))))
    (let ((cursor (value-schema-spec-to-json-schema spec))
          (layers 0))
      (loop while (stated-p cursor "oneOf")
            do (setf cursor (aref (field cursor "oneOf") 0))
               (incf layers))
      (is (= 5000 layers))
      (is (same (list "type" "string") cursor)))))

(test preserves-a-property-literally-named-__proto__-as-schema-data
  ;; The original installs each compiled property through
  ;; `Object.defineProperty' so that this name is data rather than an assignment
  ;; to the prototype.  A plist key has no such meaning, so the name is an
  ;; ordinary property name here — and the case still holds.
  (let* ((spec (list "__proto__" (list "type" "string" "required" t)))
         (schema (parameter-schema-spec-to-json-schema spec))
         (properties (field schema "properties")))
    (is (stated-p properties "__proto__"))
    (is (same (list "type" "string") (field properties "__proto__")))
    (is (same (vector "__proto__") (field schema "required")))))

;;; ---------------------------------------------------------------------------
;;; The argument validator
;;; ---------------------------------------------------------------------------
;;; The original's `validateArgs' is exercised through DEFINE-TOOL, which lands
;;; with INDEX.TS.  Its diagnostics are the contract the tool runtime will report
;;; to the model, so they are pinned here.

(test validates-arguments-against-the-parameter-schema
  (let ((spec (list "path" (list "type" "string" "required" t)
                    "limit" (list "type" "integer"))))
    (is (null (validate-args spec (list "path" "/tmp"))))
    (is (null (validate-args spec (list "path" "/tmp" "limit" 10))))
    (is (equal '("missing required property \"path\"")
               (validate-args spec +empty-object+)))
    (is (equal '("\"path\" must be a string")
               (validate-args spec (list "path" 1))))
    (is (equal '("\"limit\" must be an integer")
               (validate-args spec (list "path" "/tmp" "limit" 1.5))))
    (is (equal '("\"arguments\" must be an object")
               (validate-args spec "not-an-object")))))

(test the-tool-args-failure-carries-its-violations-and-code
  (let ((condition (make-tool-args-error '("one" "two"))))
    (is (typep condition 'tool-args-error))
    (is (typep condition 'harness.error))
    (is (equal '("one" "two") (tool-args-error-violations condition)))
    (is (string= "INVALID_ARGS" (harness.error.code condition)))
    (is (string= "invalid arguments: one; two" (harness.error.message condition)))))
