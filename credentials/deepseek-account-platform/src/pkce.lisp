;;;; pkce.lisp --- the PKCE pair and the browser callback check
;;;;
;;;; Port of the PKCE half of
;;;; `packages/credentials/deepseek-account-platform/src/index.ts': the S256 challenge,
;;;; the base64url encoding the protocol uses, the state comparison that must not leak
;;;; timing, and the callback's exact shape.
;;;;
;;;; Differences from the original:
;;;;   SHA-256 is implemented here
;;;;     The original uses `node:crypto'.  This port has no crypto library dependency, so
;;;;     the digest is the standard algorithm written out; `BASE64URL' is the other half
;;;;     of the same encoding rule.
;;;;   Random values are the caller's
;;;;     `randomBytes(32)' is the caller's source of randomness; `RANDOM-PKCE-VALUE'
;;;;     takes a byte generator so a deployment can supply a CSPRNG and a test a fixture.

(in-package #:eikonal.harness.credentials.deepseek-account-platform)

;;; ---------------------------------------------------------------------------
;;; SHA-256
;;; ---------------------------------------------------------------------------

(defparameter +sha256-k+
  (vector #x428a2f98 #x71374491 #xb5c0fbcf #xe9b5dba5 #x3956c25b #x59f111f1 #x923f82a4 #xab1c5ed5
          #xd807aa98 #x12835b01 #x243185be #x550c7dc3 #x72be5d74 #x80deb1fe #x9bdc06a7 #xc19bf174
          #xe49b69c1 #xefbe4786 #x0fc19dc6 #x240ca1cc #x2de92c6f #x4a7484aa #x5cb0a9dc #x76f988da
          #x983e5152 #xa831c66d #xb00327c8 #xbf597fc7 #xc6e00bf3 #xd5a79147 #x06ca6351 #x14292967
          #x27b70a85 #x2e1b2138 #x4d2c6dfc #x53380d13 #x650a7354 #x766a0abb #x81c2c92e #x92722c85
          #xa2bfe8a1 #xa81a664b #xc24b8b70 #xc76c51a3 #xd192e819 #xd6990624 #xf40e3585 #x106aa070
          #x19a4c116 #x1e376c08 #x2748774c #x34b0bcb5 #x391c0cb3 #x4ed8aa4a #x5b9cca4f #x682e6ff3
          #x748f82ee #x78a5636f #x84c87814 #x8cc70208 #x90befffa #xa4506ceb #xbef9a3f7 #xc67178f2)
  "The SHA-256 round constants.")

(defun %u32 (value)
  (logand value #xffffffff))

(defun %rotr (value count)
  (let ((bits 32))
    (%u32 (logior (ash value (- count)) (ash value (- bits count))))))

(defun %bytes->words (bytes offset)
  "Four big-endian bytes of BYTES at OFFSET as a 32-bit word."
  (%u32 (logior (ash (aref bytes offset) 24)
                (ash (aref bytes (+ offset 1)) 16)
                (ash (aref bytes (+ offset 2)) 8)
                (aref bytes (+ offset 3)))))

(defun sha256 (bytes)
  "The SHA-256 digest of BYTES, a vector of octets, as a 32-octet vector."
  (let* ((length (length bytes))
         (padded-length (* 64 (1+ (floor (+ length 9) 64))))
         (padded (make-array padded-length :element-type '(unsigned-byte 8) :initial-element 0)))
    (replace padded bytes)
    (setf (aref padded length) #x80)
    ;; The message length, in bits, as a 64-bit big-endian tail.
    (let ((bits (* 8 length)))
      (dotimes (index 8)
        (setf (aref padded (- padded-length 1 index))
              (ldb (byte 8 (* 8 index)) bits))))
    (let ((h (vector #x6a09e667 #xbb67ae85 #x3c6ef372 #xa54ff53a
                     #x510e527f #x9b05688c #x1f83d9ab #x5be0cd19))
          (w (make-array 64 :initial-element 0)))
      (loop for block from 0 below padded-length by 64
            do (loop for index from 0 below 16
                     do (setf (aref w index) (%bytes->words padded (+ block (* index 4)))))
               (loop for index from 16 below 64
                     do (let* ((s0 (logxor (%rotr (aref w (- index 15)) 7)
                                           (%rotr (aref w (- index 15)) 18)
                                           (ash (aref w (- index 15)) -3)))
                               (s1 (logxor (%rotr (aref w (- index 2)) 17)
                                           (%rotr (aref w (- index 2)) 19)
                                           (ash (aref w (- index 2)) -10))))
                          (setf (aref w index)
                                (%u32 (+ (aref w (- index 16)) s0
                                         (aref w (- index 7)) s1)))))
               (let ((a (aref h 0)) (b (aref h 1)) (c (aref h 2)) (d (aref h 3))
                     (e (aref h 4)) (f (aref h 5)) (g (aref h 6)) (h7 (aref h 7)))
                 (dotimes (index 64)
                   (let* ((s1 (logxor (%rotr e 6) (%rotr e 11) (%rotr e 25)))
                          (ch (logxor (logand e f) (logand (lognot e) g)))
                          (temp1 (%u32 (+ h7 s1 ch (aref +sha256-k+ index) (aref w index))))
                          (s0 (logxor (%rotr a 2) (%rotr a 13) (%rotr a 22)))
                          (maj (logxor (logand a b) (logand a c) (logand b c)))
                          (temp2 (%u32 (+ s0 maj))))
                     (setf h7 g g f f e e (%u32 (+ d temp1))
                           d c c b b a a (%u32 (+ temp1 temp2)))))
                 (setf (aref h 0) (%u32 (+ (aref h 0) a))
                       (aref h 1) (%u32 (+ (aref h 1) b))
                       (aref h 2) (%u32 (+ (aref h 2) c))
                       (aref h 3) (%u32 (+ (aref h 3) d))
                       (aref h 4) (%u32 (+ (aref h 4) e))
                       (aref h 5) (%u32 (+ (aref h 5) f))
                       (aref h 6) (%u32 (+ (aref h 6) g))
                       (aref h 7) (%u32 (+ (aref h 7) h7)))))
      (let ((digest (make-array 32 :element-type '(unsigned-byte 8))))
        (dotimes (index 8)
          (let ((word (aref h index)))
            (dotimes (byte 4)
              (setf (aref digest (+ (* index 4) byte))
                    (ldb (byte 8 (* 8 (- 3 byte))) word)))))
        digest))))

;;; ---------------------------------------------------------------------------
;;; base64url
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +base64url-alphabet+ "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  :test #'equalp
  :documentation "The URL-safe base64 alphabet, without padding.")

(defun base64url (bytes)
  "BYTES encoded as unpadded URL-safe base64."
  (let ((out (make-string-output-stream)))
    (loop for index from 0 below (length bytes) by 3
          do (let* ((b0 (aref bytes index))
                    (b1 (if (< (+ index 1) (length bytes)) (aref bytes (+ index 1)) 0))
                    (b2 (if (< (+ index 2) (length bytes)) (aref bytes (+ index 2)) 0))
                    (triple (logior (ash b0 16) (ash b1 8) b2)))
               (write-char (char +base64url-alphabet+ (ldb (byte 6 18) triple)) out)
               (write-char (char +base64url-alphabet+ (ldb (byte 6 12) triple)) out)
               (when (< (+ index 1) (length bytes))
                 (write-char (char +base64url-alphabet+ (ldb (byte 6 6) triple)) out))
               (when (< (+ index 2) (length bytes))
                 (write-char (char +base64url-alphabet+ (ldb (byte 6 0) triple)) out))))
    (get-output-stream-string out)))

(defun %ascii-bytes (text)
  (let ((bytes (make-array (length text) :element-type '(unsigned-byte 8))))
    (dotimes (index (length text) bytes)
      (setf (aref bytes index) (char-code (char text index))))))

(defun pkce-challenge (verifier)
  "The S256 challenge of VERIFIER: base64url(SHA-256(verifier))."
  (base64url (sha256 (%ascii-bytes verifier))))

(defun random-pkce-value (&optional (byte-generator nil))
  "A 32-byte base64url value, from BYTE-GENERATOR when supplied.

BYTE-GENERATOR is a function of no arguments answering a random octet, which is the
one thing a deployment and a test must supply differently."
  (unless byte-generator
    (setf byte-generator (lambda () (random 256))))
  (let ((bytes (make-array 32 :element-type '(unsigned-byte 8))))
    (dotimes (index 32)
      (setf (aref bytes index) (funcall byte-generator)))
    (base64url bytes)))

(defun state-matches-p (expected received)
  "Whether RECEIVED is exactly EXPECTED.

The comparison is length-first and then byte-wise over the whole value, so a caller
cannot learn the expected state from how long a wrong value takes to compare."
  (and (stringp expected) (stringp received)
       (= (length expected) (length received))
       (let ((difference 0))
         (dotimes (index (length expected) (zerop difference))
           (setf difference (logior difference
                                    (logxor (char-code (char expected index))
                                            (char-code (char received index)))))))))

;;; ---------------------------------------------------------------------------
;;; The browser callback
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +callback-path+ "/oauth/callback"
  :test #'equalp
  :documentation "The one path the browser callback is registered on.")

(defun parse-query (query)
  "QUERY (`a=1&b=2') as an alist of decoded names to values, duplicates kept."
  (when (null query)
    (return-from parse-query '()))
  (loop for pair in (uiop:split-string query :separator "&")
        collect (let ((equals (position #\= pair)))
                  (if equals
                      (cons (subseq pair 0 equals) (subseq pair (1+ equals)))
                      (cons pair "")))))

(defun %query-values (query name)
  (loop for (key . value) in query
        when (equal key name)
          collect value))

(defun callback-outcome (method path query expected-state &key aborted-p callback-p
                                                         (phase :waiting-browser))
  "The outcome one browser callback request answers.

Answers `(:status N [:code CODE])'.  A malformed or mismatching request is 400; a
callback that arrives late, twice, or after the browser phase ended is 410, because the
request was well formed and the flow simply cannot accept it any more."
  (let* ((states (%query-values query "state"))
         (codes (%query-values query "code"))
         (received-state (or (first states) ""))
         (valid-state (state-matches-p expected-state received-state))
         (received-code (first codes)))
    (cond
      ((or (not (equal method "GET"))
           (not (equal path +callback-path+))
           (not valid-state)
           (null received-code)
           (/= 1 (length states))
           (/= 1 (length codes)))
       (list :status 400))
      ((or aborted-p callback-p (not (eq phase :waiting-browser)))
       (list :status 410))
      (t (list :status 200 :code received-code)))))
