;;;; schema.lisp --- the native schema system's checks
;;;;
;;;; Every operator the tree uses is exercised at least once: the constructors,
;;;; the defaults and metadata, the two validation seams, the failure shape, and
;;;; the callable protocol the projection registry relies on.  The checks that
;;;; pin a refusal also pin the path, because a config channel reports the field
;;;; that failed rather than a bare sentence.

(in-package #:eikonal.harness.native.config/tests)

(in-suite config-suite)

(defun caught (thunk)
  "Call THUNK and answer the VALIDATION-ERROR it signalled, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (validation-error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Bearers and the callable protocol
;;; ---------------------------------------------------------------------------

(test a-schema-is-callable
  (let ((schema (schema-string)))
    (is (schema-p schema))
    (is (string= "ok" (funcall schema "ok")))
    (is (typep (caught (lambda () (funcall schema 1))) 'validation-error))))

(test any-passes-anything-through
  (let ((value '(:a 1 :b #(2 3))))
    (multiple-value-bind (result issues) (schema-validate (schema-any) value)
      (is (null issues))
      (is (equal value result)))))

(test a-const-is-compared-structurally
  (let ((schema (schema-const '(:a 1))))
    (is (equal '(:a 1) (schema-parse schema '(:a 1))))
    (is (typep (caught (lambda () (schema-parse schema '(:a 2)))) 'validation-error)))
  (is (eq 'null (schema-parse (schema-const 'null) 'null))))

(test a-string-is-only-a-string
  (is (string= "x" (schema-parse (schema-string) "x")))
  (is (typep (caught (lambda () (schema-parse (schema-string) 1))) 'validation-error)))

(test a-number-is-only-a-number
  (is (= 4 (schema-parse (schema-number) 4)))
  (is (equal 4.5 (schema-parse (schema-number) 4.5)))
  (is (typep (caught (lambda () (schema-parse (schema-number) "4"))) 'validation-error)))

(test a-boolean-accepts-true
  (is (eq t (schema-parse (schema-boolean) t))))

(test a-function-is-only-a-function
  (let ((schema (schema-function)))
    (is (functionp (schema-parse schema (lambda () nil))))
    (is (string= "function" (schema-to-string schema)))
    (is (typep (caught (lambda () (schema-parse schema "x"))) 'validation-error)))
  ;; SCHEMA-FROM reads the FUNCTION primitive name as this bearer too.
  (is (string= "function" (schema-to-string (schema-from 'function)))))

(test an-is-schema-uses-typing
  (is (equal "x" (schema-parse (schema-is 'string) "x")))
  (is (equal '(:a) (schema-parse (schema-is 'cons) '(:a))))
  (is (equal "x" (schema-parse (schema-is "string") "x")))
  (is (typep (caught (lambda () (schema-parse (schema-is 'string) 1)))
             'validation-error)))

;;; ---------------------------------------------------------------------------
;;; Bounds and metadata
;;; ---------------------------------------------------------------------------

(test string-length-bounds
  (let ((schema (schema-max (schema-min (schema-string) 2) 4)))
    (is (string= "abc" (schema-parse schema "abc")))
    (is (typep (caught (lambda () (schema-parse schema "a"))) 'validation-error))
    (is (typep (caught (lambda () (schema-parse schema "abcde"))) 'validation-error))))

(test number-bounds
  (let ((schema (schema-max (schema-min (schema-number) 0) 10)))
    (is (= 0 (schema-parse schema 0)))
    (is (= 10 (schema-parse schema 10)))
    (is (typep (caught (lambda () (schema-parse schema -1))) 'validation-error))
    (is (typep (caught (lambda () (schema-parse schema 11))) 'validation-error))))

(test number-step
  (let ((schema (schema-min (schema-step (schema-number) 0.1) 0)))
    (is (equal 0.3 (schema-parse schema 0.3)))
    (is (typep (caught (lambda () (schema-parse schema 0.35))) 'validation-error))))

(test natural-is-a-non-negative-integer
  (let ((schema (schema-natural)))
    (is (= 0 (schema-parse schema 0)))
    (is (= 7 (schema-parse schema 7)))
    (is (typep (caught (lambda () (schema-parse schema -1))) 'validation-error))
    (is (typep (caught (lambda () (schema-parse schema 1.5))) 'validation-error))))

(test description-role-and-meta-are-inspectable
  (let* ((described (schema-description (schema-string) "a name"))
         (roled (schema-role described :secret '(:mask t))))
    (is (equal "a name" (getf (schema-meta described) :description)))
    (is (null (getf (schema-meta described) :role)))
    (is (eq :secret (getf (schema-meta roled) :role)))
    (is (equal '(:mask t) (getf (schema-meta roled) :extra)))
    (is (equal "a name" (getf (schema-meta roled) :description)))))

(test a-copy-does-not-share-its-meta
  (let* ((base (schema-default (schema-string) "x"))
         (copy (schema-copy base)))
    (is (/= (schema-uid base) (schema-uid copy)))
    (is (equal "x" (getf (schema-meta copy) :default)))
    (setf (schema-meta copy) (append (schema-meta copy) '(:volatile t)))
    (is (null (getf (schema-meta base) :volatile)))
    (is (equal "x" (getf (schema-meta base) :default))))
  (let ((copy (schema-copy (schema-string) :type :any)))
    (is (eq :any (schema-type copy)))
    (is (= 1 (schema-parse copy 1)))))

(test the-remaining-meta-builders-attach-their-entries
  (let* ((base (schema-string))
         (hidden (schema-hidden base))
         (disabled (schema-disabled hidden))
         (collapsed (schema-collapse disabled))
         (commented (schema-comment collapsed "kept for a reader"))
         (linked (schema-link commented "https://example.test/schema"))
         (extra (schema-extra linked :custom 7))
         (deprecated (schema-deprecated extra))
         (experimental (schema-experimental deprecated))
         (badges (getf (schema-meta experimental) :badges)))
    (is (eq t (getf (schema-meta hidden) :hidden)))
    (is (eq t (getf (schema-meta disabled) :disabled)))
    (is (eq t (getf (schema-meta collapsed) :collapse)))
    (is (equal "kept for a reader" (getf (schema-meta commented) :comment)))
    (is (equal "https://example.test/schema" (getf (schema-meta linked) :link)))
    (is (= 7 (getf (schema-meta extra) :custom)))
    (is (= 2 (length badges)))
    (is (equal "deprecated" (getf (first badges) :text)))
    (is (equal "experimental" (getf (second badges) :text)))
    ;; Each builder answers a fresh node, so the base is untouched.
    (is (null (getf (schema-meta base) :hidden)))))

(test a-default-is-cloned-before-use
  ;; A default is data, not a shared structure: a caller that mutates the value
  ;; it validated must not mutate the schema.
  (let* ((default (list :a 1))
         (schema (schema-default (schema-any) default))
         (value (schema-parse schema nil)))
    (is (equal default value))
    (is (not (eq default value)))))

(test the-accessors-expose-the-payload
  (let* ((inner (schema-number))
         (array (schema-array inner))
         (dict (schema-dict inner (schema-is 'string)))
         (object (schema-object (list :n inner)))
         (transform (schema-transform inner #'identity t))
         (lazy (schema-lazy (lambda () inner)))
         (constant (schema-const 1))
         (checked (schema-is 'string))
         (made (make-schema :type :any)))
    (is (eq :array (schema-type array)))
    (is (eq inner (schema-inner array)))
    (is (eq :dict (schema-type dict)))
    (is (eq inner (schema-inner dict)))
    (is (eq :is (schema-type (schema-sk dict))))
    (is (eq :object (schema-type object)))
    (is (eq inner (getf (schema-dict-entries object) :n)))
    (is (eq :transform (schema-type transform)))
    (is (functionp (schema-callback transform)))
    (is (eq t (schema-preserve transform)))
    (is (eq :lazy (schema-type lazy)))
    (is (functionp (schema-builder lazy)))
    (is (null (schema-inner lazy)))
    (is (eq :const (schema-type constant)))
    (is (= 1 (schema-value constant)))
    (is (eq :is (schema-type checked)))
    (is (eq 'string (schema-constructor checked)))
    (is (typep (schema-uid made) '(integer 1 *)))
    (is (schema-p made))
    (is (eq made (schema-from made)))
    (is (= 3 (schema-parse made 3)))
    (is (eq :const (schema-type (schema-from "constant"))))
    (is (eq :any (schema-type (schema-from nil))))))

;;; ---------------------------------------------------------------------------
;;; Objects, defaults, and presence
;;; ---------------------------------------------------------------------------

(test an-object-fills-its-defaults
  (let ((schema (schema-object (list :limit (schema-default (schema-number) 4)
                                    :name (schema-string)))))
    (multiple-value-bind (value issues) (schema-validate schema '(:name "ops"))
      (is (null issues))
      (is (= 4 (getf value :limit)))
      (is (string= "ops" (getf value :name))))))

(test an-object-keeps-a-stated-false
  ;; NIL is both JSON false and an absent value.  Presence, not truth, decides
  ;; whether the default applies.
  (let ((schema (schema-object (list :enabled (schema-default (schema-boolean) t)))))
    (multiple-value-bind (value issues) (schema-validate schema '(:enabled nil))
      (is (null issues))
      (is (member :enabled value))
      (is (null (getf value :enabled))))))

(test an-object-refuses-a-wrong-type-with-the-path
  (let ((schema (schema-object (list :limit (schema-number)))))
    (multiple-value-bind (value issues) (schema-validate schema '(:limit "four"))
      (is (null value))
      (is (= 1 (length issues)))
      (destructuring-bind (message path) (first issues)
        (is (search "expected number" message))
        (is (search "$.limit" message))
        (is (equal '(:limit) path))))))

(test a-required-field-must-be-stated
  (let ((schema (schema-object (list :name (schema-required (schema-string))))))
    (multiple-value-bind (value issues) (schema-validate schema nil)
      (is (null value))
      (is (search "missing required value" (first (first issues)))))))

(test unknown-keys-are-preserved
  ;; The object resolver is not strict, which is the source's behavior; a
  ;; consumer that wants the key set checked does it itself.
  (let ((schema (schema-object (list :a (schema-number)))))
    (is (equal '(:a 1 :b 2) (schema-parse schema '(:a 1 :b 2))))))

(test nested-objects-report-a-nested-path
  (let ((schema (schema-object
                 (list :user (schema-object
                              (list :name (schema-string)))))))
    (multiple-value-bind (value issues) (schema-validate schema '(:user (:name 42)))
      (is (null value))
      (is (equal '(:user :name) (second (first issues)))))))

(test nested-defaulted-objects-and-arrays
  (let ((schema (schema-object
                 (list :items (schema-default (schema-array (schema-string)) #())
                       :inner (schema-object
                               (list :count (schema-default (schema-natural) 1)))))))
    (multiple-value-bind (value issues) (schema-validate schema nil)
      (is (null issues))
      (is (equalp #() (getf value :items)))
      (is (= 1 (getf (getf value :inner) :count))))))

;;; ---------------------------------------------------------------------------
;;; Arrays and dictionaries
;;; ---------------------------------------------------------------------------

(test an-array-resolves-each-element
  (let ((schema (schema-array (schema-number))))
    (multiple-value-bind (value issues) (schema-validate schema #(1 2 3))
      (is (null issues))
      (is (equalp #(1 2 3) value)))
    (multiple-value-bind (value issues) (schema-validate schema #(1 "two" 3))
      (is (null value))
      (is (search "expected number" (first (first issues))))
      (is (equal '(1) (second (first issues)))))))

(test an-array-rejects-a-string
  (let ((schema (schema-array (schema-any))))
    (is (typep (caught (lambda () (schema-parse schema "abc")))
               'validation-error))))

(test array-length-bounds
  (let ((schema (schema-max (schema-min (schema-array (schema-number)) 1) 2)))
    (is (equalp #(1) (schema-parse schema #(1))))
    (is (typep (caught (lambda () (schema-parse schema #()))) 'validation-error))
    (is (typep (caught (lambda () (schema-parse schema #(1 2 3)))) 'validation-error))))

(test a-dict-resolves-its-keys-and-values
  (let ((schema (schema-dict (schema-number) (schema-is 'string))))
    (is (equal '("a" 1 "b" 2)
               (schema-parse schema '("a" 1 "b" 2))))
    (is (typep (caught (lambda () (schema-parse schema '("a" "one"))))
               'validation-error))))

(test a-dict-defaults-to-symbol-keys
  (let ((schema (schema-dict (schema-number))))
    (is (equal '(:a 1) (schema-parse schema '(:a 1))))))

;;; ---------------------------------------------------------------------------
;;; Unions, intersections, and transforms
;;; ---------------------------------------------------------------------------

(test a-union-takes-the-first-accepting-member
  (let ((schema (schema-union (list (schema-const :one)
                                    (schema-const :two)))))
    (is (eq :two (schema-parse schema :two)))
    (is (typep (caught (lambda () (schema-parse schema :three)))
               'validation-error))))

(test a-union-can-choose-between-shaped-members
  (let ((schema (schema-union
                 (list (schema-string)
                       (schema-object (list :active (schema-boolean)))))))
    (is (string= "x" (schema-parse schema "x")))
    (multiple-value-bind (value issues) (schema-validate schema '(:active t))
      (is (null issues))
      (is (eq t (getf value :active))))))

(test an-intersection-merges-object-members
  (let ((schema (schema-intersect
                 (list (schema-object (list :a (schema-number)))
                       (schema-object (list :b (schema-string)))))))
    (multiple-value-bind (value issues) (schema-validate schema '(:a 1 :b "x"))
      (is (null issues))
      (is (= 1 (getf value :a)))
      (is (string= "x" (getf value :b))))
    (multiple-value-bind (value issues) (schema-validate schema '(:a 1 :b 2))
      (is (null value))
      (is (not (null issues))))))

(test a-transform-runs-after-its-inner-schema
  (let ((schema (schema-transform (schema-number) (lambda (value) (* 2 value)) t)))
    (is (= 8 (schema-parse schema 4)))
    (is (typep (caught (lambda () (schema-parse schema "four")))
               'validation-error))))

(test a-transform-may-refuse-a-resolved-value
  (let ((schema (schema-transform
                 (schema-number)
                 (lambda (value)
                   (when (minusp value)
                     (validation-error "must not be negative"))
                   value)
                 t)))
    (is (= 1 (schema-parse schema 1)))
    (let ((condition (caught (lambda () (schema-parse schema -1)))))
      (is (typep condition 'validation-error))
      (is (search "must not be negative" (validation-error-text condition))))))

(test a-lazy-schema-builds-once
  (let ((calls 0))
    (let ((schema (schema-lazy (lambda ()
                                 (incf calls)
                                 (schema-string)))))
      (is (string= "x" (schema-parse schema "x")))
      (is (= 1 calls))
      (is (string= "y" (schema-parse schema "y")))
      (is (= 1 calls)))))

;;; ---------------------------------------------------------------------------
;;; The failure shape and the rendering
;;; ---------------------------------------------------------------------------

(test parse-signals-and-validate-reports
  (let ((schema (schema-string)))
    (is (typep (caught (lambda () (schema-parse schema 42))) 'validation-error))
    (multiple-value-bind (value issues) (schema-validate schema 42)
      (is (null value))
      (is (= 1 (length issues)))
      (is (equal '() (second (first issues)))))))

(test a-validation-error-can-carry-a-message-and-a-path
  (let ((condition (caught (lambda () (validation-error "boom" '(:a :b))))))
    (is (equal "boom" (validation-error-message condition)))
    (is (equal '(:a :b) (validation-error-path condition)))
    (is (search "$.a.b boom" (validation-error-text condition)))
    (is (search "$.a.b boom" (princ-to-string condition)))))

(test a-validation-error-can-carry-the-issue-list
  (let ((condition (caught
                    (lambda ()
                      (error 'validation-error
                             :issues '(("first bad" (:a))
                                       ("second bad" nil)))))))
    (is (equal '(("first bad" (:a)) ("second bad" nil))
               (validation-error-issues condition)))
    (is (search "invalid config" (princ-to-string condition)))
    (is (search "first bad (at a)" (princ-to-string condition)))
    (is (search "second bad" (princ-to-string condition)))))

(test validate-passes-through-an-aggregate-issues-condition
  (let ((schema (schema-transform
                 (schema-any)
                 (lambda (value)
                   (declare (ignore value))
                   (error 'validation-error :issues '(("refused" nil))))
                 t)))
    (multiple-value-bind (value issues) (schema-validate schema 1)
      (is (null value))
      (is (equal '(("refused" nil)) issues)))))

(test a-loose-schema-answers-its-default
  (let ((schema (schema-loose (schema-default (schema-string) "fallback"))))
    (is (string= "fallback" (schema-parse schema 42)))))

(test the-type-string-is-readable
  (is (string= "string | number"
               (schema-to-string
                (schema-union (list (schema-string) (schema-number))))))
  (is (search "name?: string"
              (schema-to-string
               (schema-object (list :name (schema-string)))))))

(test schema-to-json-records-each-node-once
  (let* ((inner (schema-string))
         (outer (schema-object (list :name inner)))
         (json (schema-to-json outer))
         (refs (getf json :refs)))
    (is (= (schema-uid outer) (getf json :uid)))
    (is (= 2 (length refs)))
    (let ((data (cdr (assoc (schema-uid outer) refs))))
      (is (eq :object (getf data :type)))
      (is (= (schema-uid inner) (getf (getf data :dict) :name))))
    (let ((data (cdr (assoc (schema-uid inner) refs))))
      (is (eq :string (getf data :type))))))

(test a-malformed-slot-spec-is-an-expansion-error
  (signals error
    (macroexpand-1 '(defconfig bad-config (42))))
  (signals error
    (macroexpand-1 '(defconfig bad-config ((slot :bogus 1)))))
  (signals error
    (macroexpand-1 '(defconfig bad-config ((slot :required t :default 1))))))
