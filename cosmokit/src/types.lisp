;;;; types.lisp --- binary data, deep cloning, and structural equality
;;;;
;;;; JavaScript spells binary data as ArrayBuffer, SharedArrayBuffer, or a
;;;; typed-array view onto one.  Here it is an (UNSIGNED-BYTE 8) vector, which is
;;;; what a JSON or HTTP layer produces and what a caller writing bytes reaches
;;;; for.  With no views to speak of, the source and the buffer are the same
;;;; object and BINARY-FROM-SOURCE has nothing left to slice.

(in-package #:cosmokit)

;;; ---------------------------------------------------------------------------
;;; Binary data
;;; ---------------------------------------------------------------------------

(deftype octet-vector ()
  "The shape binary data takes here."
  '(array (unsigned-byte 8) (*)))

(defparameter +base64-alphabet+
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  "The standard base64 alphabet, in the order its sextets are numbered.")

(defun binary-is-source (value)
  "Return T when VALUE can supply binary data.

Covers both of the original's cases at once, the backing buffer and the view
onto it, because a vector here is already the bytes themselves."
  (typep value 'octet-vector))

(defun binary-from-source (source)
  "Return SOURCE as an octet vector.

The original copies a view's bytes out of its backing buffer; with no views to
normalize, a proper octet vector is returned as it stands and anything else that
is a vector is coerced."
  (if (typep source 'octet-vector)
      source
      (coerce source 'octet-vector)))

(defun binary-to-hex (source)
  "Encode SOURCE as a lowercase hex string.

The case matters: Node's `Buffer.toString('hex')`, which the original defers to
in every deployed runtime, emits lower-case digits."
  (with-output-to-string (stream)
    (loop for byte across (binary-from-source source)
          do (format stream "~(~2,'0x~)" byte))))

(defun binary-from-hex (source)
  "Decode the hex string SOURCE into an octet vector.

A trailing odd character is dropped, matching the original's tolerance for a
half-written byte pair."
  (let* ((width (* 2 (floor (length source) 2)))
         (bytes (make-array (floor width 2) :element-type '(unsigned-byte 8))))
    (loop for start from 0 below width by 2
          for position from 0
          do (setf (aref bytes position)
                   (parse-integer source :start start :end (+ start 2) :radix 16)))
    bytes))

(defun binary-to-base64 (source)
  "Encode SOURCE as a base64 string, padding the final group with `=`."
  (let* ((bytes (binary-from-source source))
         (length (length bytes))
         (result (make-string (* 4 (ceiling length 3))))
         (position 0))
    (loop for index from 0 below length by 3
          for remaining = (- length index)
          for triple = (logior (ash (aref bytes index) 16)
                               (ash (if (> remaining 1) (aref bytes (1+ index)) 0) 8)
                               (if (> remaining 2) (aref bytes (+ index 2)) 0))
          do (setf (char result position)
                   (char +base64-alphabet+ (ldb (byte 6 18) triple))
                   (char result (1+ position))
                   (char +base64-alphabet+ (ldb (byte 6 12) triple))
                   (char result (+ position 2))
                   (if (> remaining 1)
                       (char +base64-alphabet+ (ldb (byte 6 6) triple))
                       #\=)
                   (char result (+ position 3))
                   (if (> remaining 2)
                       (char +base64-alphabet+ (ldb (byte 6 0) triple))
                       #\=))
             (incf position 4))
    result))

(defun base64-sextet (character)
  "Return CHARACTER's base64 value, or NIL when it is not in the alphabet."
  (cond ((char<= #\A character #\Z) (- (char-code character) (char-code #\A)))
        ((char<= #\a character #\z) (+ 26 (- (char-code character) (char-code #\a))))
        ((char<= #\0 character #\9) (+ 52 (- (char-code character) (char-code #\0))))
        ((char= character #\+) 62)
        ((char= character #\/) 63)
        (t nil)))

(defun binary-from-base64 (source)
  "Decode the base64 string SOURCE into an octet vector.

Padding and any character outside the alphabet are skipped, so a wrapped or
newline-separated payload decodes as well as a compact one.  A final group of
one sextet carries no whole byte and contributes nothing."
  (let ((sextets (loop for character across source
                       for value = (base64-sextet character)
                       when value collect value))
        (bytes (make-array 0 :element-type '(unsigned-byte 8)
                             :adjustable t :fill-pointer 0)))
    (loop while sextets
          for group = (subseq sextets 0 (min 4 (length sextets)))
          do (setf sextets (nthcdr 4 sextets))
             (let ((value 0))
               (loop for index from 0 below 4
                     for sextet = (if (< index (length group))
                                      (nth index group)
                                      0)
                     do (setf value (logior (ash value 6) sextet)))
               (loop for index from 0 below (1- (length group))
                     do (vector-push-extend
                         (ldb (byte 8 (- 16 (* index 8))) value)
                         bytes))))
    (coerce bytes 'octet-vector)))

;;; ---------------------------------------------------------------------------
;;; Cloning and equality
;;; ---------------------------------------------------------------------------

(defun clone (source)
  "Return a deep copy of SOURCE for the shapes configuration data takes.

Plists and vectors are copied down to the leaves; strings and octet vectors are
copied one level, being already flat, and everything else is returned as it
stands.  The original threads a map through the recursion to preserve cycles;
cyclic configuration is pathological, so this walks the tree plainly."
  (cond ((stringp source) (copy-seq source))
        ((typep source 'octet-vector) (copy-seq source))
        ((consp source) (cons (clone (car source)) (clone (cdr source))))
        ((vectorp source)
         (let ((result (make-array (length source))))
           (loop for index from 0 below (length source)
                 do (setf (aref result index) (clone (aref source index))))
           result))
        (t source)))

(defun plist-equal (a b)
  "Return T when plists A and B hold the same entries, order disregarded.

The original unions the two key lists before comparing, so it regards an entry
whose value is `undefined` and an absent entry as the same thing.  Reading a
missing entry as NIL reproduces that."
  (let ((keys (union (loop for (key) on a by #'cddr collect key)
                     (loop for (key) on b by #'cddr collect key)
                     :test #'equal)))
    (loop for key in keys
          always (deep-equal (plist-value a key) (plist-value b key)))))

(defun deep-equal (a b &optional strict)
  "Return T when A and B are structurally equal.

Plists compare by key set rather than entry order, and vectors element by
element, which also covers strings and octet vectors.

STRICT drops the shortcut that treats two nullish values as equal.  The original
needs that flag because `null` and `undefined` are distinct values there, and this
port keeps them distinct too — `undefined' is NIL and JSON `null' is the symbol
`NULL' — but the shortcut is NOT implemented here: `STRICT' is accepted and
ignored, so a caller that needs `null' and `undefined' to compare equal must ask
itself.  No current caller observes the difference (SIMPLIFY compares a dict
against its default, where the two never meet)."
  (declare (ignore strict))
  (cond ((eql a b) t)
        ((and (consp a) (consp b)) (plist-equal a b))
        ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (deep-equal (aref a index) (aref b index)))))
        (t nil)))
