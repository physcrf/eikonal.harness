;;;; types.lisp --- what each type accepts and what it gives back

(in-package #:schemastery/tests)

(in-suite schemastery-suite)

(test any-accepts-everything
  (is (eq :x (funcall (schema-any) :x)))
  (is (null (funcall (schema-any) nil)))
  (is (equalp #(1 2) (funcall (schema-any) #(1 2)))))

(test never-accepts-a-value-but-yields-to-an-omission
  (signals validation-error (funcall (schema-never) 1))
  ;; a nullable input never reaches the resolver, so an omitted value passes
  (is (null (funcall (schema-never) nil))))

(test const-compares-by-value
  (is (eq :a (funcall (schema-const :a) :a)))
  (is (= 5 (funcall (schema-const 5) 5)))
  (signals validation-error (funcall (schema-const :a) :b))
  ;; a string is compared by content, not by identity
  (is (string= "s" (funcall (schema-const "s") (copy-seq "s")))))

(test string-checks-type-pattern-and-length
  (is (string= "abc" (funcall (schema-string) "abc")))
  (signals validation-error (funcall (schema-string) 5))
  (is (string= "aaa" (funcall (schema-pattern (schema-string) "^a+$") "aaa")))
  (signals validation-error (funcall (schema-pattern (schema-string) "^a+$") "b"))
  ;; the flag string's i folds into the pattern
  (is (string= "AAA" (funcall (schema-pattern (schema-string) "^a+$" "i") "AAA")))
  (is (string= "abc" (funcall (schema-min (schema-max (schema-string) 5) 2) "abc")))
  (signals validation-error (funcall (schema-max (schema-string) 2) "abc"))
  (signals validation-error (funcall (schema-min (schema-string) 5) "abc")))

(test number-checks-range-and-step
  (is (= 5 (funcall (schema-number) 5)))
  (signals validation-error (funcall (schema-number) "5"))
  (is (= 3 (funcall (schema-natural) 3)))
  (signals validation-error (funcall (schema-natural) -1))
  (signals validation-error (funcall (schema-natural) 1.5))
  ;; 0.1 has no exact binary value, so this passes only because the check runs
  ;; over the printed decimal digits rather than the float
  (is (= 0.3 (funcall (schema-step (schema-number) 0.1) 0.3)))
  (signals validation-error (funcall (schema-step (schema-number) 0.1) 0.35))
  ;; a step counts from the minimum when there is one
  (let ((schema (schema-min (schema-step (schema-number) 3) 1)))
    (is (= 4 (funcall schema 4)))
    (signals validation-error (funcall schema 5))))

(test boolean-and-function-check-their-kind
  (is (eq t (funcall (schema-boolean) t)))
  (signals validation-error (funcall (schema-boolean) 1))
  (is (null (funcall (schema-boolean) nil)))
  (is (functionp (funcall (schema-function) #'car)))
  ;; a symbol naming a function is not a function value
  (signals validation-error (funcall (schema-function) 'car)))

(test is-checks-the-class
  (is (numberp (funcall (schema-is 'integer) 3)))
  (signals validation-error (funcall (schema-is 'integer) 3.5))
  ;; the name form walks the class precedence list, so a subclass matches
  (is (schema-p (funcall (schema-is "STANDARD-OBJECT") (schema-string))))
  (signals validation-error (funcall (schema-is "STANDARD-OBJECT") 5)))

(test bitset-reports-the-keys-it-names
  (let ((schema (schema-bitset (list :read 1 :write 2 :exec 4))))
    (multiple-value-bind (value keys) (schema-resolve 3 schema '())
      (is (= 3 value))
      (is (equal '(:read :write) (coerce keys 'list))))
    ;; a key list is or-ed together
    (is (= 5 (funcall schema (vector :read :exec))))
    ;; a mask equal to the default carries no key information
    (multiple-value-bind (value keys) (schema-resolve 0 schema '())
      (is (= 0 value))
      (is (null keys)))
    (signals validation-error (funcall schema (vector "read")))
    ;; a list is not an array here; arrays are vectors
    (signals validation-error (funcall schema (list :read)))
    (signals validation-error (funcall schema "x"))))

(test array-resolves-elements-and-bounds
  (is (equalp #(1 2) (funcall (schema-array (schema-number)) #(1 2))))
  (signals validation-error (funcall (schema-array (schema-number)) (vector 1 "x")))
  (signals validation-error (funcall (schema-array (schema-number)) "not-a-vector"))
  (let ((schema (schema-max (schema-array (schema-number)) 2)))
    (is (equalp #(1) (funcall schema #(1))))
    (signals validation-error (funcall schema #(1 2 3))))
  ;; an element with a default makes the empty array legal below a minimum
  (let ((schema (schema-min (schema-array (schema-default (schema-number) 1)) 1)))
    (is (equalp #() (funcall schema #())))
    (signals validation-error (funcall (schema-min (schema-array (schema-number)) 1) #()))))

(test array-reports-the-index-it-failed-at
  (let ((condition (catch-validation-error
                    (lambda () (funcall (schema-array (schema-number)) (vector 1 "x"))))))
    (is (not (null condition)))
    (is (equal '(1) (validation-error-path condition)))
    (is (string= "$[1] expected number but got x" (validation-error-text condition)))))

(test tuple-lets-extra-elements-through-unless-strict
  (let ((schema (schema-tuple (list (schema-number) (schema-string)))))
    (is (equalp #(1 "a") (funcall schema #(1 "a"))))
    ;; positions past the declared ones pass through, which is what makes a
    ;; tuple tolerate a longer array than it declares
    (is (equalp #(1 "a" 9) (funcall schema #(1 "a" 9))))
    (is (equalp #(1 "a") (schema-resolve #(1 "a" 9) schema '() t)))
    (signals validation-error (funcall schema #(1 2)))))

(test dict-normalizes-its-keys
  (let ((schema (schema-dict (schema-number))))
    (is (equal '(:x 1 :y 2) (funcall schema (list :x 1 :y 2))))
    (signals validation-error (funcall schema (list :x "v"))))
  ;; a key schema can rename the entries it normalizes
  (let ((schema (schema-dict
                 (schema-number)
                 (schema-transform (schema-is 'symbol)
                                   (lambda (key)
                                     (intern (symbol-name key) :keyword))))))
    (is (equal '(:X 1) (funcall schema (list :x 1)))))
  ;; a key that will not resolve drops its entry when strict, and is fatal
  ;; otherwise
  (let ((schema (schema-dict (schema-number) (schema-is 'string))))
    (signals validation-error (funcall schema (list :x 1)))
    (is (null (schema-resolve (list :x 1) schema '() t)))))

(test object-declares-its-keys
  (let ((schema (schema-object (list :a (schema-number) :b (schema-string)))))
    (is (equal '(:a 1 :b "s") (funcall schema (list :a 1 :b "s"))))
    ;; an undeclared key is carried through unless strict
    (is (equal '(:a 1 :extra 2) (funcall schema (list :a 1 :extra 2))))
    (is (equal '(:a 1) (schema-resolve (list :a 1 :extra 2) schema '() t)))
    ;; a declared key the data lacks is not invented
    (is (equal '(:a 1) (funcall schema (list :a 1))))
    (signals validation-error (funcall schema (list :a "x")))
    ;; autofix drops the offending entry and keeps the rest
    (is (equal '(:a 1 :b nil) (schema-resolve (list :a 1 :b 7) schema '(:autofix t))))
    (signals validation-error (funcall schema (list :a 1 :b 7)))))

;; A reader that must keep `{}` apart from NIL registers a marker on COSMOKIT's
;; protocol.  The resolvers accept both spellings without learning the marker.
(defstruct (empty-object-marker (:constructor make-empty-object-marker)))

(defmethod cosmokit:empty-object-p ((value empty-object-marker))
  t)

(test an-explicit-empty-object-marker-resolves-as-an-empty-object
  (let ((marker (make-empty-object-marker)))
    (is (null (funcall (schema-object (list :a (schema-number))) marker)))
    (is (null (funcall (schema-dict (schema-number)) marker)))))

(test object-reports-the-key-it-failed-at
  (let ((condition (catch-validation-error
                    (lambda () (funcall (schema-object (list :port (schema-number)))
                                        (list :port "x"))))))
    (is (not (null condition)))
    (is (equal '(:port) (validation-error-path condition)))
    (is (string= "$.port expected number but got x" (validation-error-text condition)))))

(test union-tries-members-in-order
  (let ((schema (schema-union (list (schema-string) (schema-number)))))
    (is (string= "s" (funcall schema "s")))
    (is (= 5 (funcall schema 5)))
    (signals validation-error (funcall schema t)))
  ;; the first member that accepts wins, so the order is a decision
  (let ((schema (schema-union (list (schema-is 'integer) (schema-number)))))
    (is (= 1 (funcall schema 1)))
    (is (= 1.5 (funcall schema 1.5)))))

(test union-reports-its-own-type-string
  (let ((condition (catch-validation-error
                    (lambda () (funcall (schema-union (list (schema-string) (schema-number))) t)))))
    (is (not (null condition)))
    ;; the members' own failures are gathered upstream and then unused, so the
    ;; message names the union instead of them
    (is (string= "expected string | number but got T"
                 (validation-error-text condition)))))

(test intersect-merges-object-members
  (let ((schema (schema-intersect (list (schema-object (list :a (schema-number)))
                                        (schema-object (list :b (schema-string)))))))
    (is (equal '(:a 1 :b "s") (funcall schema (list :a 1 :b "s")))))
  ;; an intersection of nothing accepts anything
  (is (eq :x (funcall (schema-intersect '()) :x)))
  ;; scalar members have to agree
  (signals validation-error
    (funcall (schema-intersect (list (schema-const 1) (schema-const 2))) 1)))

(test transform-normalizes-through-its-callback
  (is (= 6 (funcall (schema-transform (schema-number) (lambda (value) (* 2 value)) t) 3)))
  (is (= 6 (funcall (schema-transform (schema-number) (lambda (value) (* 2 value))) 3)))
  ;; the callback replaces the value, so the schema's own type string is its
  ;; inner's
  (is (string= "number"
               (schema-to-string (schema-transform (schema-number)
                                                   (lambda (value) value))))))

(test lazy-builds-once-and-keeps-what-it-built
  (let* ((calls 0)
         (schema (schema-lazy (lambda () (incf calls) (schema-number)))))
    (is (= 0 calls))
    (is (= 3 (funcall schema 3)))
    (is (= 1 calls))
    (is (= 4 (funcall schema 4)))
    (is (= 1 calls))))

(test required-and-default-drive-nullable-input
  (signals validation-error (funcall (schema-required (schema-string)) nil))
  (is (string= "d" (funcall (schema-default (schema-string) "d") nil)))
  (is (null (funcall (schema-string) nil)))
  ;; an intersect takes a default from its first member, which is how a
  ;; composed schema keeps the fallback its base declared
  (is (string= "d" (funcall (schema-intersect (list (schema-default (schema-string) "d")
                                                    (schema-string)))
                            nil))))

(test a-missing-value-falls-back-to-the-declared-default
  ;; a declared default is substituted for a missing value, and the container
  ;; types declare an empty one, so they answer with an empty container rather
  ;; than with nothing.  Telling "declared an empty object" from "declared
  ;; nothing" is why the default's presence, not its value, decides.
  (is (equalp #() (funcall (schema-array (schema-number)) nil)))
  (is (equal '(:port 8080)
             (funcall (schema-object (list :port (schema-default (schema-number) 8080)
                                           :host (schema-string)))
                      nil)))
  ;; an object whose entries all stay missing reduces to nothing
  (is (null (funcall (schema-object (list :host (schema-string))) nil)))
  ;; and a type that declares no default at all passes the missing value through
  (is (null (funcall (schema-string) nil)))
  (is (null (funcall (schema-number) nil))))

(test loose-returns-the-default-instead-of-signalling
  (is (= 7 (funcall (schema-loose (schema-default (schema-number) 7)) "x")))
  (is (null (funcall (schema-loose (schema-number)) "x"))))

(test percent-is-a-bounded-step
  (let ((schema (schema-percent)))
    (is (= 0.25 (funcall schema 0.25)))
    (signals validation-error (funcall schema 2))
    (is (string= "slider" (getf (schema-meta schema) :role)))))

(test regexp-normalizes-to-a-scanner
  (let ((scanner (funcall (schema-regexp) "^a+$")))
    (is (functionp scanner))
    ;; the value is a compiled scanner, which CL-PPCRE's own entry points apply
    ;; to a string; calling it directly takes a start and end as well
    (is (not (null (cl-ppcre:scan scanner "aaa"))))
    (is (null (cl-ppcre:scan scanner "b")))))

(test array-buffer-normalizes-binary-input
  ;; binary data is an (UNSIGNED-BYTE 8) vector.  A general vector is not one,
  ;; however small its elements, because an array of numbers is a legal schema
  ;; output in its own right.
  (let ((schema (schema-array-buffer))
        (bytes (cosmokit:binary-from-hex "0102")))
    (is (equalp bytes (funcall schema bytes)))
    (signals validation-error (funcall schema (vector 1 2))))
  (let ((schema (schema-array-buffer :hex)))
    (let ((decoded (funcall schema "01ff")))
      (is (typep decoded 'cosmokit:octet-vector))
      (is (equalp (cosmokit:binary-from-hex "01ff") decoded))
      (is (equalp decoded (funcall schema decoded))))))
