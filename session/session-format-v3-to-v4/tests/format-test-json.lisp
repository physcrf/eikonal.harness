;;;; json.lisp --- the durable boundary's value checks
;;;;
;;;; Port of tests/json.spec.ts, four cases (one of them parameterized upstream).

(in-package #:eikonal.harness.session.session-format/tests)

(in-suite session-format-suite)

(defclass record-value ()
  ((value :initform 1))
  (:documentation
   "A class instance, the counterpart of the original's `class RecordValue'.

A plist is what a JSON object is here, so an instance has no JSON spelling at
all; the original refuses it by probing the prototype, which is a different route
to the same answer."))

(defun string-key (plist key)
  "The value KEY holds in PLIST, matched with EQUAL.

A plist key may be a string, and GETF compares with EQ, so a key that arrived
through a copy cannot be read back by the literal the case wrote."
  (second (member key plist :test #'equal)))

(defun cyclic-plist ()
  "One plist that contains itself, which no JSON writer can carry."
  (let ((value (list :self nil)))
    (setf (getf value :self) value)
    value))

(test refuses-values-json-cannot-preserve
  ;; The original's parameterized case holds seven values: negative zero, a
  ;; non-finite number, an undefined member, a sparse array, a symbol member, a
  ;; non-enumerable member, and an array property.  Only the non-finite number has
  ;; a counterpart — the other six are JavaScript shapes a plist cannot take, and
  ;; EIKONAL.HARNESS.UTIL.VALUES' file header names each one — so what is listed here is what
  ;; a value with no JSON spelling looks like in this model: a ratio and a
  ;; complex, a function, a plain symbol, a vector with a declared element type, a
  ;; class instance, and a cycle.
  (dolist (value (list sb-ext:single-float-positive-infinity
                       1/2
                       #c(1 2)
                       (lambda () 0)
                       'plain-symbol
                       (make-array 1 :element-type 'fixnum)
                       (make-instance 'record-value)
                       (cyclic-plist)))
    (is (signalled-with "payload is not lossless JSON"
                        (lambda () (snapshot-session-format-json value "payload"))))))

(test detaches-and-retains-repeated-non-cyclic-values-and-string-keys
  (let* ((shared (list :value 1))
         (source (list "__proto__" (list :safe t) :values (vector shared shared)))
         (snapshot (snapshot-session-format-json source))
         (values (getf snapshot :values)))
    (is (same snapshot source))
    (is (not (eq snapshot source)))
    ;; The original's two remaining assertions are that the copy is frozen and
    ;; that its prototype is `Object.prototype'.  Neither has a counterpart: a
    ;; plist cannot be made immutable, and a string key is an ordinary entry here
    ;; rather than a prototype hook, which is why `__proto__' needs no defence and
    ;; only has to survive.
    (is (same (list :safe t) (string-key snapshot "__proto__")))
    (is (same (list :value 1) (aref values 0)))
    (is (same (list :value 1) (aref values 1)))
    (is (not (eq (aref values 0) shared)))))

(test refuses-invalid-scalar-coordinates-cycles-and-custom-prototypes
  (is (signalled-with "non-negative" (lambda () (session-format-count -1 "count"))))
  (is (signalled-with "safe integer" (lambda () (session-format-safe-integer 1.5 "integer"))))
  (is (signalled-with "header" (lambda () (inspect-session-format-version (vector)))))
  (is (signalled-with "not lossless JSON"
                      (lambda () (snapshot-session-format-json (cyclic-plist)))))
  (is (signalled-with "not lossless JSON"
                      (lambda () (snapshot-session-format-json (make-instance 'record-value)))))
  (is (signalled-with "not lossless JSON"
                      (lambda () (snapshot-session-format-json
                                  (make-array 1 :element-type 'fixnum))))))

(test refuses-a-non-object-header-snapshot
  ;; The original passes `null', which is NIL here and is lossless JSON, so the
  ;; refusal is the object test rather than the value test.
  (is (signalled-with "must be a JSON object"
                      (lambda () (snapshot-session-format-header nil))))
  (is (signalled-with "isSeeded"
                      (lambda () (snapshot-session-format-header
                                  (list :version 1
                                        :id "missing-seeded"
                                        :created-at 1
                                        :delegation-depth 0))))))

(test admits-a-stated-false-seeded-flag
  ;; JSON false is NIL here and a JSON boolean is any stated T or NIL, so a
  ;; header that states false loads; JSON null is the symbol NULL, and a keyword
  ;; is a string here, so neither is a boolean.
  (let ((header (list :version 1 :id "seeded-false" :created-at 1
                      :is-seeded nil :delegation-depth 0)))
    (is (same header (snapshot-session-format-header header))))
  (is (signalled-with "isSeeded"
                      (lambda () (snapshot-session-format-header
                                  (list :version 1 :id "seeded-keyword" :created-at 1
                                        :is-seeded :false :delegation-depth 0)))))
  (is (signalled-with "isSeeded"
                      (lambda () (snapshot-session-format-header
                                  (list :version 1 :id "seeded-null" :created-at 1
                                        :is-seeded 'null :delegation-depth 0))))))
