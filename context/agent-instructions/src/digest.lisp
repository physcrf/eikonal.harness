;;;; digest.lisp --- content identity for workspace instruction duplicate suppression
;;;;
;;;; Port of @deepseek-ai/dsh-agent-instructions (src/digest.ts).
;;;;
;;;; Differences from the original:
;;;;
;;;;   SHA-1 is implemented here
;;;;     `node:crypto' is the runtime.  SBCL ships an MD5 contrib but no SHA-1, and
;;;;     this port's `util/crypto' carries neither, so the one digest this module
;;;;     needs is written out in full: the original's `createHash('sha1')' has no
;;;;     counterpart to call.
;;;;   `trim()' is an ASCII/Unicode-whitespace `string-trim'
;;;;     JavaScript's `String.prototype.trim' removes the whole WhiteSpace set,
;;;;     which is exactly the characters Common Lisp's `STRING-TRIM' is given here.

(in-package #:eikonal.harness.context.agent-instructions)

;;; ---------------------------------------------------------------------------
;;; UTF-8, which both digests and the byte budgets count in
;;; ---------------------------------------------------------------------------

(defun %utf8-encode (string)
  "STRING as a general vector of UTF-8 octets."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun %utf8-byte-length (string)
  "The number of UTF-8 octets STRING occupies, the original's `Buffer.byteLength'."
  (length (%utf8-encode string)))

(alexandria:define-constant +trim-whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The whitespace `trim()' removes at either end of instruction text.")

;;; ---------------------------------------------------------------------------
;;; SHA-1
;;; ---------------------------------------------------------------------------

(defun %sha1-octets (octets)
  "The 20-octet SHA-1 digest of OCTETS."
  (let* ((length (length octets))
         (bit-length (* 8 length))
         (remainder (mod (1+ length) 64))
         (pad-length (if (<= remainder 56) (- 56 remainder) (- 120 remainder)))
         (total (+ length 1 pad-length 8))
         (message (make-array total :element-type '(unsigned-byte 8) :initial-element 0)))
    (replace message octets)
    (setf (aref message length) #x80)
    (loop for index from 0 below 8
          do (setf (aref message (- total 1 index))
                   (ldb (byte 8 (* 8 index)) bit-length)))
    (let ((h0 #x67452301) (h1 #xEFCDAB89) (h2 #x98BADCFE) (h3 #x10325476) (h4 #xC3D2E1F0))
      (loop for chunk from 0 below total by 64
            do (let ((w (make-array 80 :element-type '(unsigned-byte 32))))
                 (loop for index from 0 below 16
                       do (setf (aref w index)
                                (logior (ash (aref message (+ chunk (* index 4))) 24)
                                        (ash (aref message (+ chunk (* index 4) 1)) 16)
                                        (ash (aref message (+ chunk (* index 4) 2)) 8)
                                        (aref message (+ chunk (* index 4) 3)))))
                 (loop for index from 16 below 80
                       do (let ((word (logxor (aref w (- index 3)) (aref w (- index 8))
                                              (aref w (- index 14)) (aref w (- index 16)))))
                            (setf (aref w index)
                                  (logand #xFFFFFFFF (logior (ash word 1) (ash word -31))))))
                 (let ((a h0) (b h1) (c h2) (d h3) (e h4))
                   (loop for index from 0 below 80
                         do (multiple-value-bind (f k)
                                (cond ((< index 20)
                                       (values (logior (logand b c) (logand (lognot b) d)) #x5A827999))
                                      ((< index 40) (values (logxor b c d) #x6ED9EBA1))
                                      ((< index 60)
                                       (values (logior (logand b c) (logand b d) (logand c d)) #x8F1BBCDC))
                                      (t (values (logxor b c d) #xCA62C1D6)))
                              (let ((temp (logand #xFFFFFFFF
                                                  (+ (logior (ash a 5) (ash a -27)) f e k (aref w index)))))
                                (setf e d
                                      d c
                                      c (logand #xFFFFFFFF (logior (ash b 30) (ash b -2)))
                                      b a
                                      a temp))))
                   (setf h0 (logand #xFFFFFFFF (+ h0 a))
                         h1 (logand #xFFFFFFFF (+ h1 b))
                         h2 (logand #xFFFFFFFF (+ h2 c))
                         h3 (logand #xFFFFFFFF (+ h3 d))
                         h4 (logand #xFFFFFFFF (+ h4 e))))))
      (let ((out (make-array 20 :element-type '(unsigned-byte 8))))
        (loop for h in (list h0 h1 h2 h3 h4)
              for base from 0 by 4
              do (loop for index from 0 below 4
                       do (setf (aref out (+ base index))
                                (ldb (byte 8 (* 8 (- 3 index))) h))))
        out))))

(defun %octets-to-hex (octets)
  "OCTETS as a lowercase hexadecimal string."
  (string-downcase
   (with-output-to-string (out)
     (loop for octet across octets do (format out "~2,'0x" octet)))))

;;; ---------------------------------------------------------------------------
;;; The two content identities
;;; ---------------------------------------------------------------------------

(defun instruction-content-sha1 (content)
  "The content identity used across instruction loading and session state.

Answers the lowercase SHA-1 digest of CONTENT's exact UTF-8 bytes."
  (%octets-to-hex (%sha1-octets (%utf8-encode content))))

(defun trimmed-instruction-digest (content)
  "The whitespace-insensitive identity used for per-directory duplicate suppression.

Leading and trailing whitespace is trimmed before hashing, so a symlinked or
byte-copied sibling that differs only by surrounding whitespace still collapses to
a single rendered file."
  (instruction-content-sha1 (string-trim +trim-whitespace+ content)))
