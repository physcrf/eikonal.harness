;;;; crypto.lisp --- canonical base64 and random version 4 identifiers
;;;;
;;;; The original is titled "UUID minting that works in every JavaScript context
;;;; this repository ships to", and that is the whole of its reason to exist:
;;;; crypto.randomUUID is a secure-context Web API, so a page or a worker served
;;;; over plain HTTP on a LAN address has no such method, while
;;;; crypto.getRandomValues is unrestricted.  One module here replaces the
;;;; per-caller polyfills.
;;;;
;;;; None of that survives the move.  /dev/urandom is readable from any context
;;;; this port runs in, so there is no gap to paper over and no polyfill to
;;;; centralize.  What is left is the two helpers that happened to live in the
;;;; same file, plus the octet draw underneath RANDOM-UUID, which a later port
;;;; needs for its own random names and which is exported rather than copied.
;;;;
;;;; Two further pieces of the original go with it.  BYTES-TO-BASE64 walks its
;;;; input in 0x8000-byte chunks because String.fromCharCode(...bytes) spreads
;;;; every byte into one call and overflows the argument limit; there is no such
;;;; limit on a loop here.  And the encoding itself leans on btoa, a Web API;
;;;; the alphabet is spelled out below instead.
;;;;
;;;; The Uuid export is the one place the port says more than the original.  That
;;;; type is a template literal of five hyphen-separated parts, which accepts any
;;;; such string; the type below checks the version 4 shape RANDOM-UUID actually
;;;; mints, so it is narrower than what it replaces.

(in-package #:eikonal.harness.util.crypto)

;;; ---------------------------------------------------------------------------
;;; Base64
;;; ---------------------------------------------------------------------------

(defun bytes-to-base64 (data)
  "Encode DATA, an octet vector, as canonical base64.

The result is padded with = to a multiple of four characters, and an empty input
gives an empty string.  The original chunks its input and joins the pieces to
stay under the argument limit of a spread call; a loop has no such limit, so this
walks the input once.

The alphabet is bound here rather than held in a DEFCONSTANT.  A constant is
compared with EQL when its file is loaded again, and two strings holding the same
characters are never EQL, so a string constant makes every reload signal
DEFCONSTANT-UNEQL.  A literal in the body is a compiled constant instead, shared
within the fasl and re-established with it."
  (declare (type (vector (unsigned-byte 8)) data))
  (let ((alphabet "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"))
    (declare (type simple-string alphabet))
    (let* ((length (length data))
           (groups (floor length 3))
           (rest (mod length 3))
           (encoded (make-string (* 4 (ceiling length 3)))))
      (flet ((emit (position value)
               (setf (char encoded position) (char alphabet value))))
        (dotimes (group groups)
          (let* ((source (* group 3))
                 (target (* group 4))
                 (first (aref data source))
                 (second (aref data (+ source 1)))
                 (third (aref data (+ source 2))))
            (emit target (ash first -2))
            (emit (+ target 1) (logior (ash (logand first 3) 4) (ash second -4)))
            (emit (+ target 2) (logior (ash (logand second 15) 2) (ash third -6)))
            (emit (+ target 3) (logand third 63))))
        (let ((target (* groups 4))
              (source (* groups 3)))
          (cond
            ((= rest 1)
             (let ((first (aref data source)))
               (emit target (ash first -2))
               (emit (+ target 1) (ash (logand first 3) 4))
               (setf (char encoded (+ target 2)) #\=)
               (setf (char encoded (+ target 3)) #\=)))
            ((= rest 2)
             (let ((first (aref data source))
                   (second (aref data (+ source 1))))
               (emit target (ash first -2))
               (emit (+ target 1) (logior (ash (logand first 3) 4) (ash second -4)))
               (emit (+ target 2) (ash (logand second 15) 2))
               (setf (char encoded (+ target 3)) #\=))))))
      encoded)))

;;; ---------------------------------------------------------------------------
;;; Random identifiers
;;; ---------------------------------------------------------------------------

(defun random-octets (count)
  "Return COUNT octets from the system random source.

The original asks the platform for these through crypto.getRandomValues.  The
system random device is the same source with no context restrictions, and this
port reads it directly.  A read of this size is filled in one call; /dev/urandom
does not report a short read and does not reach end of file."
  (with-open-file (stream "/dev/urandom" :element-type '(unsigned-byte 8))
    (let ((buffer (make-array count :element-type '(unsigned-byte 8))))
      (read-sequence buffer stream)
      buffer)))

(defun random-uuid ()
  "Return a random RFC 9562 version 4 identifier as a lowercase string.

Sixteen octets are drawn and two of them are pinned, the version 4 in the high
nibble of the seventh and the variant 10 in the eighth, after which the octets
are spelled in the 8-4-4-4-12 grouping the standard asks for."
  (let ((octets (random-octets 16)))
    (setf (aref octets 6) (logior (logand (aref octets 6) #x0f) #x40))
    (setf (aref octets 8) (logior (logand (aref octets 8) #x3f) #x80))
    (with-output-to-string (stream)
      (dotimes (index 16)
        (when (member index '(4 6 8 10))
          (write-char #\- stream))
        (format stream "~(~2,'0x~)" (aref octets index))))))

(defun %uuid-p (value)
  "Return T when VALUE has the shape RANDOM-UUID mints.

The hyphens fall at the four positions the grouping asks for, the version nibble
is 4, the variant nibble is one of 8, 9, a, and b, and every other character is a
hexadecimal digit."
  (and (stringp value)
       (= (length value) 36)
       (loop for index from 0 below 36
             for character = (char value index)
             always (cond ((member index '(8 13 18 23)) (char= character #\-))
                          ((= index 14) (char= character #\4))
                          ((= index 19) (and (find character "89ab") t))
                          (t (and (digit-char-p character 16) t))))))

(deftype uuid ()
  "The shape RANDOM-UUID mints, an RFC 9562 version 4 identifier.

The original declares this as a template literal of five hyphen-separated parts,
which any such string satisfies.  This one checks the version and variant bits
too, so it is narrower than what it replaces.  Being a SATISFIES type it walks
the string per TYPEP, which is nothing at this length."
  '(satisfies %uuid-p))

;;; ---------------------------------------------------------------------------
;;; Base64 decoding
;;; ---------------------------------------------------------------------------

(defun %base64-sextet (character)
  "CHARACTER's six-bit value, or NIL when it is not a base64 alphabet member."
  (cond
    ((char<= #\A character #\Z) (- (char-code character) (char-code #\A)))
    ((char<= #\a character #\z) (+ 26 (- (char-code character) (char-code #\a))))
    ((char<= #\0 character #\9) (+ 52 (- (char-code character) (char-code #\0))))
    ((char= character #\+) 62)
    ((char= character #\/) 63)
    (t nil)))

(defun base64-to-bytes (text)
  "TEXT decoded from canonical base64, or a refusal naming the violation.

The alphabet is standard base64 with `=' padding only in the final group, which is
what BYTES-TO-BASE64 produces and what a canonical request must carry."
  (unless (stringp text)
    (error "base64 input must be a string"))
  (let ((length (length text)))
    (unless (zerop (mod length 4))
      (error "base64 input length must be a multiple of four"))
    (let ((padding (cond ((and (>= length 2)
                              (char= (char text (- length 1)) #\=)
                              (char= (char text (- length 2)) #\=))
                          2)
                         ((and (plusp length) (char= (char text (- length 1)) #\=)) 1)
                         (t 0)))
          (octets (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
      (loop for index from 0 below length by 4
            do (let* ((final (>= (+ index 4) length))
                      (sextets (loop for offset from 0 below 4
                                     for character = (char text (+ index offset))
                                     collect (cond
                                               ((char= character #\=)
                                                (unless (and final (>= offset (- 4 padding)))
                                                  (error "base64 padding must end the input"))
                                                0)
                                               (t (or (%base64-sextet character)
                                                      (error "base64 input contains an invalid character")))))))
                 (let ((value (logior (ash (first sextets) 18)
                                      (ash (second sextets) 12)
                                      (ash (third sextets) 6)
                                      (fourth sextets)))
                       (bytes (if final (- 3 padding) 3)))
                   (dotimes (offset bytes)
                     (vector-push-extend (ldb (byte 8 (- 16 (* 8 offset))) value) octets)))))
      (coerce octets '(simple-array (unsigned-byte 8) (*))))))
