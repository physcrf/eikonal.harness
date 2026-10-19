;;;; base64.lisp --- canonical base64 audio
;;;;
;;;; Port of the encoding checks in `packages/experimental/api-speech-to-text/src/index.ts':
;;;; the controller accepts only canonical base64 and bounds the encoded text before it
;;;; decodes anything.

(in-package #:eikonal.harness.experimental.speech-to-text)

(defparameter +base64-alphabet+
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  "The standard base64 alphabet.")

(defun %base64-value (character)
  (position character +base64-alphabet+))

(defun %base64-decode-validated (text)
  "TEXT decoded; TEXT must already pass CANONICAL-BASE64-P."
  (let* ((clean (subseq text 0 (- (length text)
                                  (if (and (plusp (length text))
                                           (char= (char text (1- (length text))) #\=))
                                      (if (and (> (length text) 1)
                                               (char= (char text (- (length text) 2)) #\=))
                                          2
                                          1)
                                      0))))
         (bytes (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
    (loop for index from 0 below (length clean) by 4
          do (let* ((c0 (%base64-value (char clean index)))
                    (c1 (%base64-value (char clean (+ index 1))))
                    (c2 (and (< (+ index 2) (length clean))
                             (%base64-value (char clean (+ index 2)))))
                    (c3 (and (< (+ index 3) (length clean))
                             (%base64-value (char clean (+ index 3)))))
                    (triple (logior (ash c0 18) (ash c1 12)
                                    (ash (or c2 0) 6) (or c3 0))))
               (vector-push-extend (ldb (byte 8 16) triple) bytes)
               (when c2 (vector-push-extend (ldb (byte 8 8) triple) bytes))
               (when c3 (vector-push-extend (ldb (byte 8 0) triple) bytes))))
    (coerce bytes '(vector (unsigned-byte 8)))))

(defun base64-decode (text)
  "TEXT decoded from canonical standard base64, or NIL when it is not."
  (when (canonical-base64-p text)
    (%base64-decode-validated text)))

(defun base64-encode (bytes)
  "BYTES encoded as standard base64 with padding."
  (let ((out (make-string-output-stream)))
    (loop for index from 0 below (length bytes) by 3
          do (let* ((b0 (aref bytes index))
                    (b1 (if (< (+ index 1) (length bytes)) (aref bytes (+ index 1)) 0))
                    (b2 (if (< (+ index 2) (length bytes)) (aref bytes (+ index 2)) 0))
                    (triple (logior (ash b0 16) (ash b1 8) b2)))
               (write-char (char +base64-alphabet+ (ldb (byte 6 18) triple)) out)
               (write-char (char +base64-alphabet+ (ldb (byte 6 12) triple)) out)
               (if (< (+ index 1) (length bytes))
                   (write-char (char +base64-alphabet+ (ldb (byte 6 6) triple)) out)
                   (write-char #\= out))
               (if (< (+ index 2) (length bytes))
                   (write-char (char +base64-alphabet+ (ldb (byte 6 0) triple)) out)
                   (write-char #\= out))))
    (get-output-stream-string out)))

(defun canonical-base64-p (text)
  "Whether TEXT is standard base64 with canonical padding."
  (and (stringp text)
       (plusp (length text))
       (zerop (mod (length text) 4))
       (every (lambda (character)
                (or (char= character #\=) (%base64-value character)))
              text)
       (let ((padding 0))
         (loop for index from (1- (length text)) downto 0
               while (char= (char text index) #\=)
               do (incf padding))
         (<= padding 2))
       (equal (base64-encode (%base64-decode-validated text)) text)))

(defun max-encoded-length (max-audio-bytes)
  "The longest canonical base64 text that can encode MAX-AUDIO-BYTES."
  (* 4 (ceiling max-audio-bytes 3)))

(defun checked-audio (encoded max-audio-bytes max-duration-seconds)
  "ENCODED decoded and validated, answering the decoded octets.

The encoded length is judged before decoding, because decoding hostile text is exactly
the work a size limit exists to avoid."
  (when (or (not (stringp encoded))
            (> (length encoded) (max-encoded-length max-audio-bytes)))
    (error "Audio is invalid or exceeds the configured byte limit"))
  (let ((audio (base64-decode encoded)))
    (unless audio
      (error "Audio must use canonical base64 encoding"))
    (when (> (length audio) max-audio-bytes)
      (error "Audio exceeds the configured byte limit"))
    (validate-wave audio max-duration-seconds)
    audio))
