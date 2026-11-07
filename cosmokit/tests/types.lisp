;;;; types.lisp --- cloning, structural equality, and binary data

(in-package #:cosmokit/tests)

(in-suite cosmokit-suite)

(test clone-copies-the-tree
  (let* ((original (list :a (vector 1 (list :b 2))))
         (copy (clone original)))
    (is (equalp original copy))
    ;; nothing is shared below the top, so writing to one leaves the other
    (setf (aref (second copy) 0) 99)
    (is (= 1 (aref (second original) 0)))))

(test clone-leaves-scalars-and-flat-vectors-alone
  (is (eq :a (clone :a)))
  (is (eql 5 (clone 5)))
  ;; a string and an octet vector are already flat, so a one-level copy is all
  ;; there is to make
  (let ((text (copy-seq "abc")))
    (is (string= text (clone text))))
  (let ((bytes (octets 1 2)))
    (is (typep (clone bytes) 'octet-vector))
    (is (equalp bytes (clone bytes)))))

(test deep-equal-compares-by-structure
  (is (deep-equal (list :a 1) (list :a 1)))
  (is (deep-equal (vector 1 (list :a 1)) (vector 1 (list :a 1))))
  (is (deep-equal "abc" (copy-seq "abc")))
  (is (deep-equal nil nil))
  (is (not (deep-equal (list :a 1) (list :a 2))))
  (is (not (deep-equal (vector 1) (vector 1 2))))
  (is (not (deep-equal (list :a 1) nil)))
  ;; a ratio and a float are different values, as `1 === 1.0` is false in the
  ;; original
  (is (not (deep-equal 1 1.0))))

(test deep-equal-ignores-entry-order
  (is (deep-equal (list :a 1 :b 2) (list :b 2 :a 1)))
  ;; the original unions the key lists, so an entry holding NIL and an absent
  ;; entry are the same thing
  (is (deep-equal (list :a 1) (list :a 1 :b nil)))
  (is (not (deep-equal (list :a 1) (list :b 1))))
  ;; and the comparison reaches into nested objects
  (is (deep-equal (list :a (list :x 1 :y 2)) (list :a (list :y 2 :x 1)))))

(test binary-hex-round-trips
  (is (string= "000fff" (binary-to-hex (octets 0 15 255))))
  ;; lowercase, which is what the runtime the original defers to emits
  (is (string= "01ff" (binary-to-hex (octets 1 255))))
  (is (equalp (octets 1 2 255) (binary-from-hex "0102ff")))
  (is (equalp (octets 1 2 255) (binary-from-hex "0102FF")))
  ;; a half-written byte pair is dropped rather than misread
  (is (equalp (octets 1 2) (binary-from-hex "0102f")))
  (is (equalp (octets) (binary-from-hex ""))))

(test binary-base64-round-trips
  (is (string= "TWFu" (binary-to-base64 (octets 77 97 110))))
  ;; the final group is padded
  (is (string= "TWE=" (binary-to-base64 (octets 77 97))))
  (is (string= "TQ==" (binary-to-base64 (octets 77))))
  (is (string= "" (binary-to-base64 (octets))))
  (is (string= "AAAA" (binary-to-base64 (octets 0 0 0))))
  (is (string= "////" (binary-to-base64 (octets 255 255 255))))
  (is (equalp (octets 77 97 110) (binary-from-base64 "TWFu")))
  (is (equalp (octets 77 97) (binary-from-base64 "TWE=")))
  (is (equalp (octets 77) (binary-from-base64 "TQ==")))
  ;; characters outside the alphabet are skipped, so a wrapped payload decodes
  (is (equalp (octets 77 97 110) (binary-from-base64 "TWFu
"))))

(test binary-source-predicate-spans-both-js-cases
  ;; the backing buffer and the view onto it are one thing here, a vector of
  ;; bytes, so one predicate answers for both
  (is (binary-is-source (octets 1 2)))
  (is (typep (binary-from-source (octets 1 2)) 'octet-vector))
  (is (not (binary-is-source (vector 1 2))))
  (is (not (binary-is-source "01ff"))))
