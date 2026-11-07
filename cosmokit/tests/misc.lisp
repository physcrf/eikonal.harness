;;;; misc.lisp --- nullability, object shape, and the plist helpers

(in-package #:cosmokit/tests)

(in-suite cosmokit-suite)

(test is-nullable-covers-both-js-spellings
  ;; `null` and `undefined` are one value here, so this is NIL's own predicate
  (is (is-nullable nil))
  (is (not (is-nullable 0)))
  (is (not (is-nullable "")))
  ;; an empty array is a value, not an omission
  (is (not (is-nullable (vector)))))

(test empty-object-is-a-protocol-not-nil
  ;; The default knows no marker: an owner of one registers a method, which is
  ;; what keeps this layer independent of any particular JSON reader.
  (is (not (empty-object-p nil)))
  (is (not (empty-object-p (list :a 1))))
  (is (not (empty-object-p (vector)))))

(test is-plain-object-reads-a-plist
  (is (is-plain-object (list :a 1)))
  (is (is-plain-object (list "a" 1)))
  ;; a vector is an array, and an empty plist is not an object to the original
  ;; either, its check being falsy for a nullish value
  (is (not (is-plain-object (vector 1 2))))
  (is (not (is-plain-object (list 1 2))))
  (is (not (is-plain-object nil)))
  (is (not (is-plain-object "abc"))))

(test plist-value-reads-by-key-and-forgives-a-non-plist
  (is (= 1 (plist-value (list :a 1 :b 2) :a)))
  (is (= 2 (plist-value (list :a 1 :b 2) :b)))
  (is (null (plist-value (list :a 1) :c)))
  (is (null (plist-value nil :a)))
  ;; a container that is not a plist has no entries, which is what indexing a
  ;; JavaScript string by a name answers too
  (is (null (plist-value "abc" :a)))
  (is (null (plist-value 5 :a))))

(test filter-keys-keeps-what-the-predicate-accepts
  (is (equal '(:b 2)
             (filter-keys (list :a 1 :b 2)
                          (lambda (key value)
                            (declare (ignore value))
                            (eq key :b)))))
  ;; the predicate is handed both the key and the value
  (is (equal '(:a 1 :b 2)
             (filter-keys (list :a 1 :b 2)
                          (lambda (key value)
                            (declare (ignore key))
                            (numberp value)))))
  (is (null (filter-keys nil (constantly t)))))

(test value-map-keeps-the-key-set
  (is (equal '(:a 2 :b 3)
             (value-map (list :a 1 :b 2)
                        (lambda (value key)
                          (declare (ignore key))
                          (1+ value)))))
  ;; the callback also receives the key
  (is (equal '(:a :a :b :b)
             (value-map (list :a 1 :b 2)
                        (lambda (value key)
                          (declare (ignore value))
                          key)))))

(test pick-selects-keys
  (is (equal '(:a 1 :c 3) (pick (list :a 1 :b 2 :c 3) (list :a :c))))
  ;; an entry whose value is NIL is dropped, being indistinguishable from an
  ;; absent one here
  (is (equal '(:a 1) (pick (list :a 1 :b nil) (list :a :b))))
  (is (equal '(:a 1 :b nil) (pick (list :a 1 :b nil) (list :a :b) t)))
  (is (equal '(:a 1 :b 2) (pick (list :a 1 :b 2))))
  (is (null (pick (list :a 1) (list :b)))))
