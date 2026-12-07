;;;; values.lisp --- what counts as JSON, and what a snapshot copies

(in-package #:eikonal.harness.util.values/tests)

(in-suite values-suite)

;;; ---------------------------------------------------------------------------
;;; The type whitelist
;;; ---------------------------------------------------------------------------

(test accepts-the-scalars-json-carries
  (is (is-json-value nil))
  (is (is-json-value t))
  ;; The symbol NULL is JSON null in EIKONAL.HARNESS.UTIL.JSON's model, and it is the one
  ;; symbol that is neither a keyword nor refused; see the file header.
  (is (is-json-value 'null))
  (is (is-json-value 0))
  (is (is-json-value -17))
  (is (is-json-value 1.5))
  (is (is-json-value ""))
  (is (is-json-value "会话")))

(test accepts-a-keyword-as-the-string-its-name-spells
  ;; Every closed union tag in this port is a keyword, and a durable tagged shape
  ;; has to cross this boundary; a keyword is the one symbol with a spelling of
  ;; its own.
  (is (is-json-value :keyword))
  (is (is-json-value :|two words|))
  (is (is-json-value '(:type :text :kind :model)))
  (is (is-json-value (vector :a :b)))
  (multiple-value-bind (snapshot present) (snapshot-json-value '(:type :text))
    (is (not (null present)))
    (is (equal '(:type :text) snapshot))))

(test refuses-values-with-no-json-spelling
  ;; A symbol that is neither a keyword nor NULL has no spelling of its own, and
  ;; a character is not a string.  The octet vector is the one worth stating: it
  ;; is a vector, so a port that accepted any vector would let binary into a
  ;; session file as a list of byte values.
  (is (not (is-json-value 'symbol)))
  ;; Only CL:NULL is null; a symbol that merely has the same name is not.
  (is (not (is-json-value (make-symbol "NULL"))))
  (is (not (is-json-value #\a)))
  (is (not (is-json-value #'is-json-value)))
  (is (not (is-json-value (make-hash-table))))
  (is (not (is-json-value 1/2)))
  (is (not (is-json-value #c(1 2))))
  (is (not (is-json-value (make-array 2 :element-type '(unsigned-byte 8))))))

(test refuses-a-number-json-cannot-carry
  (is (not (is-json-value sb-ext:double-float-positive-infinity)))
  (is (is-json-value most-positive-double-float))
  (is (is-json-value 0.0)))

(test accepts-nested-plists-and-vectors
  (is (is-json-value '(:a 1 :b #("x" 2.0) :c (:d nil))))
  (is (is-json-value (vector 1 (list :k "v") (vector))))
  (is (is-json-value (list "" 0))))

(test refuses-a-list-that-is-not-a-plist
  (is (not (is-json-value '(1 2 3))))
  (is (not (is-json-value '(#\a #\b)))))

(test refuses-a-plist-key-that-is-neither-symbol-nor-string
  (is (not (is-json-value (list 1.0 :value))))
  (is (not (is-json-value (list (cons 1 2) :value)))))

;;; ---------------------------------------------------------------------------
;;; Cycles
;;; ---------------------------------------------------------------------------

(test refuses-a-cycle-through-an-array
  (let ((value (make-array 1)))
    (setf (aref value 0) value)
    (is (not (is-json-value value)))))

(test refuses-a-cycle-through-a-plist
  (let ((value (list :self nil)))
    (setf (second value) value)
    (is (not (is-json-value value)))))

(test allows-one-child-shared-by-two-parents
  ;; The table holds the path from the root, not everything seen, so a diamond is
  ;; accepted and only a real cycle is refused.
  (let ((child (vector 1 2)))
    (is (is-json-value (list :a child :b child)))
    (is (is-json-value (vector child child)))
    (is (is-json-value (vector (list :a child) (list :a child))))))

;;; ---------------------------------------------------------------------------
;;; Snapshots
;;; ---------------------------------------------------------------------------

(test snapshot-detaches-arrays-and-plists
  (let* ((inner (vector 1 2))
         (source (list :inner inner :name "a"))
         (snapshot (snapshot-json-value source)))
    (is (not (eq source snapshot)))
    (is (deep-equal-json source snapshot))
    (setf (aref inner 0) :changed)
    (setf (getf source :name) "b")
    (is (equalp (vector 1 2) (getf snapshot :inner)))
    (is (string= "a" (getf snapshot :name)))))

(test snapshot-copies-strings
  (let* ((source (list :name (copy-seq "abc")))
         (snapshot (snapshot-json-value source)))
    (setf (char (second source) 0) #\z)
    (is (string= "abc" (getf snapshot :name)))))

(test snapshot-preserves-entry-order
  (is (equal '(:b 2 :a 1 :c 3)
             (snapshot-json-value (list :b 2 :a 1 :c 3)))))

(test snapshot-tells-false-from-a-refusal
  ;; Both answers have NIL as the snapshot, so the second value carries the whole
  ;; distinction: NIL is JSON false, which is a value, and a refusal answers NIL
  ;; too.  The original spends `undefined` on the refusal and `null` on the value,
  ;; which needs two nullish values to be different.
  (multiple-value-bind (snapshot present) (snapshot-json-value nil)
    (is (null snapshot))
    (is (not (null present))))
  (multiple-value-bind (snapshot present) (snapshot-json-value 'plain-symbol)
    (is (null snapshot))
    (is (not present)))
  (multiple-value-bind (snapshot present) (snapshot-json-value (vector 1))
    (is (equalp (vector 1) snapshot))
    (is (not (null present)))))

(test snapshot-of-an-empty-vector-stays-an-vector
  ;; The reason vectors are vectors here rather than lists: an empty array has to
  ;; stay distinguishable from the false NIL stands for, which is the empty plist.
  (multiple-value-bind (snapshot present) (snapshot-json-value (vector))
    (is (vectorp snapshot))
    (is (zerop (length snapshot)))
    (is (not (null present)))))

;;; ---------------------------------------------------------------------------
;;; Comparison
;;; ---------------------------------------------------------------------------

(test compares-arrays-and-objects-structurally
  (is (deep-equal-json '(:a 1 :b #(1 2)) '(:b #(1 2) :a 1)))
  (is (deep-equal-json "x" "x"))
  (is (not (deep-equal-json '(:a 1) '(:a 2))))
  (is (not (deep-equal-json #(1 2) #(1 2 3))))
  (is (not (deep-equal-json #(1 2) '(:a 1)))))

(test compares-strings-by-their-characters
  ;; The reason this is a case at all: a string built twice from the same text is
  ;; two objects, and a JSON comparison that answered "different" would be wrong
  ;; for every caller that reads the same value from two places.
  (is (deep-equal-json (copy-seq "text") (copy-seq "text")))
  (is (not (deep-equal-json (copy-seq "text") (copy-seq "other"))))
  (is (deep-equal-json '(:a (copy-seq "x")) '(:a (copy-seq "x"))))
  (is (not (deep-equal-json '(:a (copy-seq "x")) '(:a (copy-seq "y"))))))

(test counts-a-stated-false-entry-as-a-key
  ;; This is what separates it from COSMOKIT:DEEP-EQUAL, which unions the key sets
  ;; and so calls these two the same.
  (is (not (deep-equal-json '(:a 1) '(:a 1 :b nil))))
  (is (deep-equal-json '(:a 1 :b nil) '(:a 1 :b nil)))
  (is (not (deep-equal-json '(:a nil) '(:a 'null))))
  (is (deep-equal-json '(:a 'null) '(:a 'null))))

(test an-integer-and-a-float-of-the-same-value-differ
  (is (deep-equal-json 1 1))
  (is (not (deep-equal-json 1 1.0)))
  (is (not (deep-equal-json 1.0 1.0d0))))

;;; ---------------------------------------------------------------------------
;;; The shared-structure contract
;;; ---------------------------------------------------------------------------

(test deep-freeze-answers-the-value-it-was-given
  (let ((object (list :a 1 :b (vector 2))))
    (is (eq object (deep-freeze object)))
    (is (eq object (deep-freeze (deep-freeze object)))))
  (is (eq "text" (deep-freeze "text")))
  (is (eq :keyword (deep-freeze :keyword)))
  (is (null (deep-freeze nil))))

(test deep-freeze-does-not-actually-hold-anything-still
  ;; The honest half of the contract.  Common Lisp cannot make a value immutable,
  ;; so this pins what the port actually does rather than what the name suggests:
  ;; a write after DEEP-FREEZE succeeds, and the caller is the one keeping the
  ;; promise.  Should a future port find a way to enforce it, this test is the
  ;; one that has to change.
  (let ((object (list :a 1)))
    (deep-freeze object)
    (setf (getf object :a) 2)
    (is (equal '(:a 2) object))))

;;; ---------------------------------------------------------------------------
;;; Unreachable variants and the declared type
;;; ---------------------------------------------------------------------------

(test assert-never-names-the-value-and-the-context
  (let ((message (handler-case (assert-never :stray "the dispatch")
                   (unreachable-variant-error (condition) (princ-to-string condition)))))
    (is (search "the dispatch" message))
    (is (search ":STRAY" message))))

(test assert-never-leaves-the-context-out-when-absent
  (is (string= "unreachable variant: :STRAY"
               (handler-case (assert-never :stray)
                 (unreachable-variant-error (condition) (princ-to-string condition))))))

(test json-value-type-accepts-what-the-predicate-accepts
  (is (typep '(:a #(1 "x")) 'json-value))
  (is (typep nil 'json-value))
  (is (typep 'null 'json-value))
  (is (typep :keyword 'json-value))
  (is (not (typep 'plain-symbol 'json-value)))
  (is (not (typep (make-array 1 :element-type '(unsigned-byte 8)) 'json-value))))


(defun eikonal.harness.util.json/tests::run-tests ()
  "Run the JSON and values suites."
  (let ((json (run 'eikonal.harness.util.json/tests::json-suite))
        (values (run 'eikonal.harness.util.json/tests::values-suite)))
    (explain! json)
    (explain! values)
    (unless (and (results-status json) (results-status values))
      (error "json/values tests failed."))))
