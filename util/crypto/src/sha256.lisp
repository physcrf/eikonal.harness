;;;; sha256.lisp --- SHA-256 and HMAC-SHA-256
;;;;
;;;; The port has no digest library, and the webhook adapters need one: GitHub
;;;; signs every delivery with HMAC-SHA-256 over the exact body.  This file is the
;;;; standard FIPS 180-4 construction, written over 32-bit words, plus HMAC per RFC
;;;; 2104 and a constant-time comparison for the signature check.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no original in this port
;;;;     Upstream calls Node's `crypto.createHmac', which is not a seam in this
;;;;     port.  The primitive lives here, with test vectors from FIPS 180-4 and
;;;;     RFC 4231.
;;;;   Text is UTF-8
;;;;     `createHmac(...).update(string)' encodes UTF-8; STRING-TO-OCTETS does the
;;;;     same, and a byte vector passes through unchanged.

(in-package #:eikonal.harness.util.crypto)

(defparameter +sha256-round-constants+
  #(#x428a2f98 #x71374491 #xb5c0fbcf #xe9b5dba5 #x3956c25b #x59f111f1 #x923f82a4 #xab1c5ed5
    #xd807aa98 #x12835b01 #x243185be #x550c7dc3 #x72be5d74 #x80deb1fe #x9bdc06a7 #xc19bf174
    #xe49b69c1 #xefbe4786 #x0fc19dc6 #x240ca1cc #x2de92c6f #x4a7484aa #x5cb0a9dc #x76f988da
    #x983e5152 #xa831c66d #xb00327c8 #xbf597fc7 #xc6e00bf3 #xd5a79147 #x06ca6351 #x14292967
    #x27b70a85 #x2e1b2138 #x4d2c6dfc #x53380d13 #x650a7354 #x766a0abb #x81c2c92e #x92722c85
    #xa2bfe8a1 #xa81a664b #xc24b8b70 #xc76c51a3 #xd192e819 #xd6990624 #xf40e3585 #x106aa070
    #x19a4c116 #x1e376c08 #x2748774c #x34b0bcb5 #x391c0cb3 #x4ed8aa4a #x5b9cca4f #x682e6ff3
    #x748f82ee #x78a5636f #x84c87814 #x8cc70208 #x90befffa #xa4506ceb #xbef9a3f7 #xc67178f2)
  "The 64 round constants of SHA-256.")

(defparameter +sha256-initial-state+
  #(#x6a09e667 #xbb67ae85 #x3c6ef372 #xa54ff53a
    #x510e527f #x9b05688c #x1f83d9ab #x5be0cd19)
  "The initial hash state of SHA-256.")

(defun string-to-octets (string)
  "STRING's UTF-8 octets, as a vector of (UNSIGNED-BYTE 8)."
  (let ((octets (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
    (loop for character across string
          for code = (char-code character)
          do (cond
               ((< code #x80)
                (vector-push-extend code octets))
               ((< code #x800)
                (vector-push-extend (logior #xc0 (ash code -6)) octets)
                (vector-push-extend (logior #x80 (logand code #x3f)) octets))
               ((< code #x10000)
                (vector-push-extend (logior #xe0 (ash code -12)) octets)
                (vector-push-extend (logior #x80 (logand (ash code -6) #x3f)) octets)
                (vector-push-extend (logior #x80 (logand code #x3f)) octets))
               (t
                (vector-push-extend (logior #xf0 (ash code -18)) octets)
                (vector-push-extend (logior #x80 (logand (ash code -12) #x3f)) octets)
                (vector-push-extend (logior #x80 (logand (ash code -6) #x3f)) octets)
                (vector-push-extend (logior #x80 (logand code #x3f)) octets))))
    (coerce octets '(simple-array (unsigned-byte 8) (*)))))

(defun %as-octets (value)
  "VALUE as a simple octet vector: text is encoded, a byte vector passes through."
  (if (stringp value)
      (string-to-octets value)
      (coerce value '(simple-array (unsigned-byte 8) (*)))))

(defun %u32 (value)
  (logand value #xffffffff))

(defun %rotr (word count)
  (%u32 (logior (ash word (- count)) (ash word (- 32 count)))))

(defun %sha256-block (state block)
  "Fold one 64-octet BLOCK into STATE's eight words, in place."
  (let ((w (make-array 64)))
    (dotimes (index 16)
      (setf (aref w index)
            (logior (ash (aref block (* index 4)) 24)
                    (ash (aref block (1+ (* index 4))) 16)
                    (ash (aref block (+ 2 (* index 4))) 8)
                    (aref block (+ 3 (* index 4))))))
    (loop for index from 16 below 64
          do (let* ((w15 (aref w (- index 15)))
                    (w2 (aref w (- index 2)))
                    (s0 (%u32 (logxor (%rotr w15 7) (%rotr w15 18) (ash w15 -3))))
                    (s1 (%u32 (logxor (%rotr w2 17) (%rotr w2 19) (ash w2 -10)))))
               (setf (aref w index)
                     (%u32 (+ (aref w (- index 16)) s0 (aref w (- index 7)) s1)))))
    (let ((a (aref state 0)) (b (aref state 1)) (c (aref state 2)) (d (aref state 3))
          (e (aref state 4)) (f (aref state 5)) (g (aref state 6)) (h (aref state 7)))
      (dotimes (index 64)
        (let* ((s1 (%u32 (logxor (%rotr e 6) (%rotr e 11) (%rotr e 25))))
               (ch (%u32 (logxor (logand e f) (logand (lognot e) g))))
               (t1 (%u32 (+ h s1 ch (aref +sha256-round-constants+ index) (aref w index))))
               (s0 (%u32 (logxor (%rotr a 2) (%rotr a 13) (%rotr a 22))))
               (maj (%u32 (logxor (logand a b) (logand a c) (logand b c))))
               (t2 (%u32 (+ s0 maj))))
          (setf h g g f f e e (%u32 (+ d t1))
                d c c b b a a (%u32 (+ t1 t2)))))
      (setf (aref state 0) (%u32 (+ (aref state 0) a))
            (aref state 1) (%u32 (+ (aref state 1) b))
            (aref state 2) (%u32 (+ (aref state 2) c))
            (aref state 3) (%u32 (+ (aref state 3) d))
            (aref state 4) (%u32 (+ (aref state 4) e))
            (aref state 5) (%u32 (+ (aref state 5) f))
            (aref state 6) (%u32 (+ (aref state 6) g))
            (aref state 7) (%u32 (+ (aref state 7) h)))))
  state)

(defun sha256 (value)
  "SHA-256 of VALUE as a 32-octet vector; text is encoded UTF-8."
  (let* ((message (%as-octets value))
         (length (length message))
         (padded-length (* 64 (ceiling (+ length 9) 64)))
         (padded (make-array padded-length :element-type '(unsigned-byte 8) :initial-element 0))
         (state (copy-seq +sha256-initial-state+)))
    (replace padded message)
    (setf (aref padded length) #x80)
    ;; The bit length, big-endian, in the final eight octets.
    (let ((bits (* 8 length)))
      (loop for index from 0 below 8
            do (setf (aref padded (+ (- padded-length 8) index))
                     (ldb (byte 8 (* 8 (- 7 index))) bits))))
    (loop for offset from 0 below padded-length by 64
          do (%sha256-block state (subseq padded offset (+ offset 64))))
    (let ((digest (make-array 32 :element-type '(unsigned-byte 8))))
      (dotimes (index 8)
        (let ((word (aref state index)))
          (setf (aref digest (* index 4)) (ldb (byte 8 24) word)
                (aref digest (1+ (* index 4))) (ldb (byte 8 16) word)
                (aref digest (+ 2 (* index 4))) (ldb (byte 8 8) word)
                (aref digest (+ 3 (* index 4))) (ldb (byte 8 0) word))))
      digest)))

(defun hmac-sha256 (key message)
  "HMAC-SHA-256 of MESSAGE under KEY, as a 32-octet vector."
  (let ((key (%as-octets key)))
    (when (> (length key) 64)
      (setf key (sha256 key)))
    (let ((padded (make-array 64 :element-type '(unsigned-byte 8) :initial-element 0)))
      (replace padded key)
      (let* ((inner (make-array 64 :element-type '(unsigned-byte 8)))
             (outer (make-array 64 :element-type '(unsigned-byte 8))))
        (dotimes (index 64)
          (setf (aref inner index) (logxor (aref padded index) #x36)
                (aref outer index) (logxor (aref padded index) #x5c)))
        (sha256 (concatenate '(vector (unsigned-byte 8))
                             outer
                             (sha256 (concatenate '(vector (unsigned-byte 8))
                                                  inner (%as-octets message)))))))))

(defun octets-to-hex (octets)
  "OCTETS as lowercase hexadecimal text."
  (with-output-to-string (out)
    (loop for octet across octets
          do (write-string (format nil "~(~2,'0x~)" octet) out))))

(defun sha256-hex (value)
  "SHA-256 of VALUE as lowercase hexadecimal text."
  (octets-to-hex (sha256 value)))

(defun hmac-sha256-hex (key message)
  "HMAC-SHA-256 of MESSAGE under KEY as lowercase hexadecimal text."
  (octets-to-hex (hmac-sha256 key message)))

(defun constant-time-equal-p (left right)
  "Whether LEFT and RIGHT are equal, without an early exit on the first difference."
  (let ((left (%as-octets left))
        (right (%as-octets right)))
    (and (= (length left) (length right))
         (let ((difference 0))
           (dotimes (index (length left))
             (setf difference (logior difference
                                      (logxor (aref left index) (aref right index)))))
           (zerop difference)))))
