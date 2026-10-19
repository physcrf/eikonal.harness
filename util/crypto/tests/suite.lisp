;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.crypto/tests)

(def-suite crypto-suite
  :description "Canonical base64 and random version 4 identifiers.")

(in-suite crypto-suite)

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'crypto-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness crypto Common Lisp port~%" passed)
    (unless passed
      (error "The harness crypto test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; SHA-256 and HMAC-SHA-256
;;; ---------------------------------------------------------------------------

(test sha256-matches-the-fips-vectors
  (is (equal "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
             (sha256-hex "")))
  (is (equal "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
             (sha256-hex "abc")))
  (is (equal "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
             (sha256-hex "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")))
  ;; A byte vector hashes the same octets as its text.
  (is (equal (sha256-hex "abc")
             (sha256-hex (string-to-octets "abc")))))

(test hmac-sha256-matches-rfc-4231
  ;; Case 1: 20-octet 0x0b key over "Hi There".
  (let ((key (make-array 20 :element-type '(unsigned-byte 8) :initial-element #x0b)))
    (is (equal "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
               (hmac-sha256-hex key "Hi There"))))
  ;; Case 2: key "Jefe" over "what do ya want for nothing?".
  (is (equal "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
             (hmac-sha256-hex "Jefe" "what do ya want for nothing?"))))

(test a-long-key-is-hashed-first
  ;; RFC 4231 case 6: a 131-octet 0xaa key.
  (let ((key (make-array 131 :element-type '(unsigned-byte 8) :initial-element #xaa)))
    (is (equal "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"
               (hmac-sha256-hex key "Test Using Larger Than Block-Size Key - Hash Key First")))))

(test constant-time-equality-compares-content-and-length
  (is (constant-time-equal-p "abc" "abc"))
  (is (not (constant-time-equal-p "abc" "abd")))
  (is (not (constant-time-equal-p "abc" "ab")))
  (is (constant-time-equal-p (string-to-octets "abc") "abc")))

(test base64-decoding-round-trips-and-refuses-non-canonical-input
  (dolist (value (list (list) (list 0) (list 1 2 3) (list 255 254 253 252) (list 1 2 3 4 5)))
    (let* ((octets (coerce value '(simple-array (unsigned-byte 8) (*))))
           (encoded (bytes-to-base64 octets)))
      (is (equalp octets (base64-to-bytes encoded)))))
  ;; Invalid length, alphabet, and padding.
  ;; Two characters plus `==' is the canonical one-byte form, so it stays valid.
  (is (= 1 (length (base64-to-bytes "ab=="))))
  (dolist (text (list "abc" "ab$d" "a=bc" "ab=c" "====" "a==="))
    (signals error (base64-to-bytes text))))
