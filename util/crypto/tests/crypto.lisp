;;;; crypto.lisp --- the encoding and the identifiers

(in-package #:eikonal.harness.util.crypto/tests)

(in-suite crypto-suite)

(defun octets (string)
  "Return STRING's ASCII characters as an octet vector."
  (map '(vector (unsigned-byte 8)) #'char-code string))

(defun octet-vector (&rest values)
  (make-array (length values) :element-type '(unsigned-byte 8)
                               :initial-contents values))

;;; ---------------------------------------------------------------------------
;;; Base64
;;; ---------------------------------------------------------------------------

(test encodes-the-standard-vectors
  ;; RFC 4648 section 10, which is what the original's own cases come down to.
  (is (string= "" (bytes-to-base64 (octets ""))))
  (is (string= "Zg==" (bytes-to-base64 (octets "f"))))
  (is (string= "Zm8=" (bytes-to-base64 (octets "fo"))))
  (is (string= "Zm9v" (bytes-to-base64 (octets "foo"))))
  (is (string= "Zm9vYg==" (bytes-to-base64 (octets "foob"))))
  (is (string= "Zm9vYmE=" (bytes-to-base64 (octets "fooba"))))
  (is (string= "Zm9vYmFy" (bytes-to-base64 (octets "foobar")))))

(test encodes-the-bytes-the-original-pins
  ;; The original's own case, chosen to reach the padding and the two highest
  ;; alphabet positions at once.
  (is (string= "AH+A/w==" (bytes-to-base64 (octet-vector 0 127 128 255)))))

(test pads-the-final-group-to-four-characters
  (is (zerop (count #\= (bytes-to-base64 (octet-vector 1 2 3)))))
  (is (= 2 (count #\= (bytes-to-base64 (octet-vector 1 2 3 4)))))
  (is (= 1 (count #\= (bytes-to-base64 (octet-vector 1 2 3 4 5)))))
  (is (zerop (count #\= (bytes-to-base64 (octet-vector 1 2 3 4 5 6)))))
  (is (zerop (mod (length (bytes-to-base64 (octet-vector 1 2 3 4 5))) 4))))

(test encodes-every-alphabet-position
  ;; A three-octet group whose first octet is four times the wanted index puts
  ;; that index in the first output position, so the sixty-four groups name the
  ;; whole alphabet.
  (let ((seen (make-hash-table :test #'eql)))
    (loop for value from 0 below 64
          do (setf (gethash (char (bytes-to-base64 (octet-vector (* value 4) 0 0)) 0) seen) t))
    (is (= 64 (hash-table-count seen)))
    (is (loop for character being the hash-keys of seen
              always (and (find character
                                "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
                          t)))
    (is (not (gethash #\= seen)))))

(test encodes-the-whole-octet-range
  (let ((encoded (bytes-to-base64 (make-array 256 :element-type '(unsigned-byte 8)
                                                  :initial-contents (loop for value from 0 below 256
                                                                          collect value)))))
    (is (= 344 (length encoded)))
    (is (= 2 (count #\= encoded)))
    (is (loop for character across encoded
              always (and (find character
                                "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
                          t)))))

(test encodes-a-run-longer-than-the-originals-chunk
  ;; The original walks its input in 0x8000-byte chunks to keep a spread call
  ;; under the argument limit.  There is no such limit here, but the input it
  ;; chose is still worth keeping: it is the case that would expose a walk that
  ;; lost its place across a boundary.
  (let ((encoded (bytes-to-base64 (make-array 32769 :element-type '(unsigned-byte 8)
                                                    :initial-element 65))))
    (is (= 43692 (length encoded)))
    (is (string= (with-output-to-string (stream)
                   (dotimes (round 10923)
                     (write-string "QUFB" stream)))
                 encoded))))

;;; ---------------------------------------------------------------------------
;;; Random identifiers
;;; ---------------------------------------------------------------------------

(test random-uuid-mints-the-version-4-shape
  (is (loop repeat 64 always (typep (random-uuid) 'uuid)))
  (let ((identifier (random-uuid)))
    (is (= 36 (length identifier)))
    (is (char= #\4 (char identifier 14)))
    (is (find (char identifier 19) "89ab"))
    (is (every (lambda (index) (char= #\- (char identifier index))) '(8 13 18 23)))))

(test random-uuid-mints-distinct-identifiers
  (let ((seen (make-hash-table :test #'equal)))
    (dotimes (round 64)
      (setf (gethash (random-uuid) seen) t))
    (is (= 64 (hash-table-count seen)))))

(test uuid-type-rejects-other-shapes
  ;; A version 1 identifier, the shape RFC 9562 section 5.1 gives.
  (is (not (typep "c232ab00-9414-11ec-b3c8-9f6bdeced846" 'uuid)))
  (is (not (typep "00000000-0000-4000-0000-000000000000" 'uuid)))
  (is (not (typep "00000000-0000-4000-8000-00000000000" 'uuid)))
  (is (not (typep "00000000-0000-4000-8000-0000000000000" 'uuid)))
  (is (not (typep "00000000-0000-4000-8000-00000000-0000" 'uuid)))
  (is (not (typep "0000000g-0000-4000-8000-000000000000" 'uuid)))
  (is (not (typep 0 'uuid)))
  (is (not (typep nil 'uuid))))

(test uuid-type-accepts-a-pinned-identifier
  (is (typep "00000000-0000-4000-8000-000000000000" 'uuid))
  (is (typep "ffffffff-ffff-4fff-bfff-ffffffffffff" 'uuid)))
