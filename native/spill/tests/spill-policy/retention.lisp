;;;; retention.lisp --- ordered head/tail retention

(in-package #:eikonal.harness.native.spill-policy/tests)

(in-suite spill-policy-suite)

(defun text (string)
  (list :type :text :text string))

(defun image (&optional (id "image-1"))
  (list :type :image :attachment (list :attachment-id id)))

(defun character-price (block)
  "One token per character, images at a flat cost."
  (if (text-block-p block) (length (getf block :text)) 50))

(test only-text-and-images-are-retainable
  (is (text-block-p (text "x")))
  (is (image-block-p (image)))
  (is (retainable-block-p (text "x")))
  (is (retainable-block-p (image)))
  (is (not (retainable-block-p (list :type :file :path "a")))))

(test a-fitting-content-list-is-kept-whole
  (let ((retained (retain-content (vector (text "abc")) 10 #'character-price)))
    (is (= 1 (length (retained-content-head retained))))
    (is (zerop (length (retained-content-tail retained))))
    (is (zerop (retained-content-omitted-bytes retained)))
    (is (zerop (retained-content-omitted-images retained)))))

(test over-budget-text-keeps-half-a-budget-at-each-end
  ;; Budget 20 splits 10/10: the head keeps the first ten characters, the tail
  ;; the last ten, and the middle is omitted.
  (let* ((content (vector (text (make-string 100 :initial-element #\a))))
         (retained (retain-content content 20 #'character-price)))
    (is (= 10 (length (getf (aref (retained-content-head retained) 0) :text))))
    (is (= 10 (length (getf (aref (retained-content-tail retained) 0) :text))))
    (is (= 80 (retained-content-omitted-bytes retained)))
    (is (zerop (retained-content-omitted-images retained)))))

(test an-indivisible-image-leaves-its-space-unused
  ;; The image costs 50, more than either half budget, so it is omitted whole
  ;; rather than cut; the text end still fills its own half.
  (let* ((content (vector (image) (text (make-string 100 :initial-element #\b))))
         (retained (retain-content content 60 #'character-price)))
    (is (zerop (length (retained-content-head retained))))
    (is (= 30 (length (getf (aref (retained-content-tail retained) 0) :text))))
    (is (= 70 (retained-content-omitted-bytes retained)))
    (is (= 1 (retained-content-omitted-images retained)))))

(test omitted-bytes-count-utf-8-not-characters
  ;; One character outside ASCII is two bytes, so the omission is counted in the
  ;; encoded length the spill preview will carry.
  (let* ((content (vector (text (concatenate 'string (make-string 50 :initial-element #\é)
                                            (make-string 50 :initial-element #\a)))))
         (retained (retain-content content 20 #'character-price)))
    (is (= 10 (length (getf (aref (retained-content-head retained) 0) :text))))
    ;; 100 characters / 150 bytes: the head keeps ten two-byte characters and the
    ;; tail ten one-byte ones, so 150 − 30 = 120 bytes are omitted.
    (is (= 120 (retained-content-omitted-bytes retained)))))

(test a-zero-budget-retains-nothing
  (let* ((content (vector (text "hello") (image)))
         (retained (retain-content content 0 #'character-price)))
    (is (zerop (length (retained-content-head retained))))
    (is (zerop (length (retained-content-tail retained))))
    (is (= 5 (retained-content-omitted-bytes retained)))
    (is (= 1 (retained-content-omitted-images retained)))))
