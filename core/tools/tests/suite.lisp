;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:dsh.core.tools/tests)

(def-suite tools-suite
  :description "The enforced JSON Schema subset and the author schema DSL that compiles to it.")

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded.

DSH.UTIL.VALUES' comparison is what the original's `toEqual' is: key order is not
part of an object's identity, and a general vector compares element-wise.  These
tests need it, because a compiled schema node is compared entry by entry and the
order it was built in is not the point of the comparison."
  (deep-equal-json a b))

(defun field (object name)
  "NAME's value in OBJECT, a wire object of the model the schema layer uses."
  (json-object-field object name))

(defun stated-p (object name)
  "Whether OBJECT states NAME, whether or not its value is NIL."
  (nth-value 1 (json-object-field object name)))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun violations-of (schema &optional object-root)
  "The violations SCHEMA is refused with, or an error when it is accepted.

The original's helper of the same name: a schema outside the subset must be
refused by the assertion, and what the tests compare is the violation list it
carries rather than a message."
  (let ((condition (signalled-condition
                    (lambda ()
                      (if object-root
                          (assert-object-json-schema schema)
                          (assert-supported-json-schema schema))))))
    (cond ((null condition) (error "expected schema rejection"))
          ((typep condition 'json-schema-error)
           (json-schema-error-violations condition))
          (t (error "expected a JSON-SCHEMA-ERROR, got ~a" condition)))))

(defun accepted-p (schema)
  "Whether SCHEMA is accepted by the raw-schema assertion."
  (not (signals-p (lambda () (assert-supported-json-schema schema)))))

(defun asserted (schema)
  "SCHEMA, asserted, so a value can be validated against it."
  (assert-supported-json-schema schema))

(defun validated (spec value)
  "The violations of VALUE against the parameter schema SPEC, at the argument root."
  (validate-json-schema-value (parameter-schema-spec-to-json-schema spec) value ""))

;;; ---------------------------------------------------------------------------
;;; Values the JSON model has no literal for
;;; ---------------------------------------------------------------------------

(defparameter +non-finite+ sb-ext:single-float-positive-infinity
  "A number JSON carries without loss it does not: an infinity.

The original's cases use `NaN' here, and SBCL signals on the arithmetic that
would build one, so the infinity stands in — both are non-finite, which is the
whole of what these cases ask.")

(defun a-ratio ()
  "A number whose JSON spelling does not exist."
  1/2)

(defun a-cycle ()
  "A plist that holds itself, which has no snapshot."
  (let ((plist (list "self" nil)))
    (setf (cadr plist) plist)
    plist))

(defun tool (name description parameters output)
  "One tool SDK schema: the model-facing schema plus the canonical output schema.

Both projections read this one shape, which is what `ToolSdkSchema' is in the
original — a `ToolSchema' with the output schema added."
  (list "name" name "description" description "parameters" parameters "output" output))

(defun described-tool (description)
  "A tool whose DESCRIPTION reaches both emission sites of the Python projection.

One field carries the same text, so a case about escaping sees the docstring and
the field comment in one rendering."
  (tool "weird" description
        (parameter-schema-spec-to-json-schema
         (list "field" (list "type" "string" "required" t "description" description)))
        (list "type" "string")))

(defun text-occurrences (needle text)
  "How many times NEEDLE appears in TEXT."
  (loop with start = 0
        for position = (search needle text :start2 start)
        while position
        do (setf start (+ position (length needle)))
        count 1))

(defun index-of (needle text)
  "Where NEEDLE first appears in TEXT, or NIL."
  (search needle text))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'tools-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness tools Common Lisp port~%" passed)
    (unless passed
      (error "The harness tools test suite failed."))
    passed))