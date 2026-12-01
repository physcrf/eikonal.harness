;;;; sha256.lisp --- the digest every attachment identity is made of
;;;;
;;;; There is no upstream file to port: the original reaches `node:crypto''s
;;;; `createHash('sha256')' in `store.ts', `file-store.ts', and
;;;; `request-image.ts'.  This port carries no crypto library and no external
;;;; binary, so the one algorithm those three files need is written out in full
;;;; here — the same reading EIKONAL.HARNESS.CONTEXT.AGENT-INSTRUCTIONS records for SHA-1,
;;;; and for the same reason.
;;;;
;;;; Three members cover the three uses: a one-shot digest, a streaming state (a
;;;; staged object is hashed chunk by chunk without being collected), and the
;;;; lowercase hexadecimal spelling that every attachment id and object path is
;;;; addressed by.  The state is a structure rather than a closure so that a
;;;; caller can hand it to a writer and finish it afterwards, which is what the
;;;; staging loop does.
;;;;
;;;; The implementation is FIPS 180-4 with no shortcuts: the message is padded
;;;; in the state's own buffer, the schedule is expanded to 64 words, and the
;;;; eight working variables are folded back into the chaining value per block.

(in-package #:eikonal.harness.attachment.attachment-local)

;;; ---------------------------------------------------------------------------
;;; Constants
;;; ---------------------------------------------------------------------------

(defparameter +sha256-k+
  #(#x428a2f98 #x71374491 #xb5c0fbcf #xe9b5dba5 #x3956c25b #x59f111f1 #x923f82a4 #xab1c5ed5
    #xd807aa98 #x12835b01 #x243185be #x550c7dc3 #x72be5d74 #x80deb1fe #x9bdc06a7 #xc19bf174
    #xe49b69c1 #xefbe4786 #x0fc19dc6 #x240ca1cc #x2de92c6f #x4a7484aa #x5cb0a9dc #x76f988da
    #x983e5152 #xa831c66d #xb00327c8 #xbf597fc7 #xc6e00bf3 #xd5a79147 #x06ca6351 #x14292967
    #x27b70a85 #x2e1b2138 #x4d2c6dfc #x53380d13 #x650a7354 #x766a0abb #x81c2c92e #x92722c85
    #xa2bfe8a1 #xa81a664b #xc24b8b70 #xc76c51a3 #xd192e819 #xd6990624 #xf40e3585 #x106aa070
    #x19a4c116 #x1e376c08 #x2748774c #x34b0bcb5 #x391c0cb3 #x4ed8aa4a #x5b9cca4f #x682e6ff3
    #x748f82ee #x78a5636f #x84c87814 #x8cc70208 #x90befffa #xa4506ceb #xbef9a3f7 #xc67178f2)
  "The sixty-four round constants, as the standard lists them.")

(alexandria:define-constant +sha256-block-bytes+ 64
  :test #'equalp
  :documentation "Bytes in one compression block.")

;;; ---------------------------------------------------------------------------
;;; The streaming state
;;; ---------------------------------------------------------------------------

(defstruct (sha256-state
            (:constructor make-sha256-state ()))
  "The running digest of a message fed in one or more chunks.

H is the chaining value, BUFFER the bytes of the block being filled, BUFFERED how
many bytes it holds, and BYTES how many the whole message has carried — which the
padding needs, so the length is counted rather than recovered."
  (h (make-array 8 :element-type '(unsigned-byte 32)
                 :initial-contents '(#x6a09e667 #xbb67ae85 #x3c6ef372 #xa54ff53a
                                     #x510e527f #x9b05688c #x1f83d9ab #x5be0cd19))
     :type (simple-array (unsigned-byte 32) (8)))
  (buffer (make-array +sha256-block-bytes+ :element-type '(unsigned-byte 8)
                                           :initial-element 0)
          :type (simple-array (unsigned-byte 8) (64)))
  (buffered 0 :type (unsigned-byte 7))
  (bytes 0 :type (unsigned-byte 64)))

;;; ---------------------------------------------------------------------------
;;; The round functions
;;; ---------------------------------------------------------------------------

(defun %rotr32 (value count)
  "VALUE rotated right by COUNT bits within 32."
  (logand #xffffffff
          (logior (ash value (- count))
                  (ash value (- 32 count)))))

(defun %sha256-compress (state block offset)
  "Fold the block at BLOCK's OFFSET into STATE's chaining value."
  (let ((w (make-array 64 :element-type '(unsigned-byte 32)))
        (h (sha256-state-h state)))
    (dotimes (index 16)
      (let ((base (+ offset (* index 4))))
        (setf (aref w index)
              (logior (ash (aref block base) 24)
                      (ash (aref block (1+ base)) 16)
                      (ash (aref block (+ base 2)) 8)
                      (aref block (+ base 3))))))
    (loop for index from 16 below 64
          do (let ((small-0 (aref w (- index 15)))
                   (small-1 (aref w (- index 2))))
               (setf (aref w index)
                     (logand #xffffffff
                             (+ (aref w (- index 16))
                                (logxor (%rotr32 small-0 7)
                                        (%rotr32 small-0 18)
                                        (ash small-0 -3))
                                (aref w (- index 7))
                                (logxor (%rotr32 small-1 17)
                                        (%rotr32 small-1 19)
                                        (ash small-1 -10)))))))
    (let ((a (aref h 0)) (b (aref h 1)) (c (aref h 2)) (d (aref h 3))
          (e (aref h 4)) (f (aref h 5)) (g (aref h 6)) (hh (aref h 7)))
      (dotimes (index 64)
        (let* ((big-1 (logxor (%rotr32 e 6) (%rotr32 e 11) (%rotr32 e 25)))
               (choose (logior (logand e f)
                               (logand (logand (lognot e) #xffffffff) g)))
               (temp-1 (logand #xffffffff
                               (+ hh big-1 choose (aref +sha256-k+ index) (aref w index))))
               (big-0 (logxor (%rotr32 a 2) (%rotr32 a 13) (%rotr32 a 22)))
               (majority (logior (logand a b) (logand a c) (logand b c)))
               (temp-2 (logand #xffffffff (+ big-0 majority))))
          (setf hh g
                g f
                f e
                e (logand #xffffffff (+ d temp-1))
                d c
                c b
                b a
                a (logand #xffffffff (+ temp-1 temp-2)))))
      (setf (aref h 0) (logand #xffffffff (+ (aref h 0) a)))
      (setf (aref h 1) (logand #xffffffff (+ (aref h 1) b)))
      (setf (aref h 2) (logand #xffffffff (+ (aref h 2) c)))
      (setf (aref h 3) (logand #xffffffff (+ (aref h 3) d)))
      (setf (aref h 4) (logand #xffffffff (+ (aref h 4) e)))
      (setf (aref h 5) (logand #xffffffff (+ (aref h 5) f)))
      (setf (aref h 6) (logand #xffffffff (+ (aref h 6) g)))
      (setf (aref h 7) (logand #xffffffff (+ (aref h 7) hh)))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Feeding and finishing
;;; ---------------------------------------------------------------------------

(defun sha256-update (state octets)
  "Feed OCTETS, a `(unsigned-byte 8)' vector, into STATE and answer STATE."
  (declare (type (vector (unsigned-byte 8)) octets))
  (let* ((buffer (sha256-state-buffer state))
         (buffered (sha256-state-buffered state))
         (length (length octets))
         (index 0))
    (incf (sha256-state-bytes state) length)
    (when (plusp buffered)
      (let ((take (min (- +sha256-block-bytes+ buffered) length)))
        (replace buffer octets :start1 buffered :end1 (+ buffered take)
                              :start2 0 :end2 take)
        (incf buffered take)
        (incf index take)
        (when (= buffered +sha256-block-bytes+)
          (%sha256-compress state buffer 0)
          (setf buffered 0))))
    (loop while (<= (+ index +sha256-block-bytes+) length)
          do (%sha256-compress state octets index)
             (incf index +sha256-block-bytes+))
    (when (< index length)
      (replace buffer octets :start1 0 :end1 (- length index)
                              :start2 index :end2 length)
      (setf buffered (- length index)))
    (setf (sha256-state-buffered state) buffered)
    state))

(defun sha256-final (state)
  "Pad and finish STATE, answering the 32-octet digest.

STATE is consumed: the padding is written into its own buffer, so a caller that
wants a second digest starts from a fresh state."
  (let* ((buffer (sha256-state-buffer state))
         (buffered (sha256-state-buffered state))
         (bit-length (* 8 (sha256-state-bytes state))))
    (setf (aref buffer buffered) #x80)
    (incf buffered)
    (when (> buffered 56)
      (fill buffer 0 :start buffered :end +sha256-block-bytes+)
      (%sha256-compress state buffer 0)
      (setf buffered 0))
    (fill buffer 0 :start buffered :end 56)
    (loop for index from 0 below 8
          do (setf (aref buffer (- +sha256-block-bytes+ 1 index))
                   (ldb (byte 8 (* 8 index)) bit-length)))
    (%sha256-compress state buffer 0)
    (let ((digest (make-array 32 :element-type '(unsigned-byte 8)))
          (h (sha256-state-h state)))
      (dotimes (index 8)
        (let ((word (aref h index))
              (base (* index 4)))
          (setf (aref digest base) (ldb (byte 8 24) word)
                (aref digest (1+ base)) (ldb (byte 8 16) word)
                (aref digest (+ base 2)) (ldb (byte 8 8) word)
                (aref digest (+ base 3)) (ldb (byte 8 0) word))))
      digest)))

;;; ---------------------------------------------------------------------------
;;; Spelings
;;; ---------------------------------------------------------------------------

(defun octets-to-hex (octets)
  "OCTETS as a lowercase hexadecimal string."
  (with-output-to-string (stream)
    (loop for octet across octets
          do (format stream "~(~2,'0x~)" octet))))

(defun sha256-octets (octets)
  "The 32-octet SHA-256 digest of OCTETS, a `(unsigned-byte 8)' vector."
  (sha256-final (sha256-update (make-sha256-state) octets)))

(defun sha256-hex (octets)
  "The lowercase hexadecimal SHA-256 digest of OCTETS."
  (octets-to-hex (sha256-octets octets)))

(defun sha256-finish-hex (state)
  "Finish STATE and answer its digest as a lowercase hexadecimal string."
  (octets-to-hex (sha256-final state)))
