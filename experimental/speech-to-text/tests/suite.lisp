;;;; suite.lisp --- the audio checks

(in-package #:eikonal.harness.experimental.speech-to-text/tests)

(def-suite speech-suite :description "The speech capability's audio validation.")

(in-suite speech-suite)

(defun put-u16 (bytes offset value)
  (setf (aref bytes offset) (ldb (byte 8 0) value)
        (aref bytes (+ offset 1)) (ldb (byte 8 8) value)))

(defun put-u32 (bytes offset value)
  (setf (aref bytes offset) (ldb (byte 8 0) value)
        (aref bytes (+ offset 1)) (ldb (byte 8 8) value)
        (aref bytes (+ offset 2)) (ldb (byte 8 16) value)
        (aref bytes (+ offset 3)) (ldb (byte 8 24) value)))

(defun put-text (bytes offset text)
  (loop for index from 0 below (length text)
        do (setf (aref bytes (+ offset index)) (char-code (char text index)))))

(defun make-wave (&key (samples 16000))
  "A canonical recording of SAMPLES 16-bit samples (one second at 16 kHz)."
  (let* ((data-bytes (* 2 samples))
         (bytes (make-array (+ 44 data-bytes) :element-type '(unsigned-byte 8)
                                                  :initial-element 0)))
    (put-text bytes 0 "RIFF")
    (put-u32 bytes 4 (+ 36 data-bytes))
    (put-text bytes 8 "WAVE")
    (put-text bytes 12 "fmt ")
    (put-u32 bytes 16 16)
    (put-u16 bytes 20 1)
    (put-u16 bytes 22 1)
    (put-u32 bytes 24 16000)
    (put-u32 bytes 28 32000)
    (put-u16 bytes 32 2)
    (put-u16 bytes 34 16)
    (put-text bytes 36 "data")
    (put-u32 bytes 40 data-bytes)
    bytes))

(test a-canonical-recording-answers-its-duration
  (is (= 1 (validate-wave (make-wave) 120)))
  (is (= (/ 1 2) (validate-wave (make-wave :samples 8000) 120)))
  ;; Over the duration bound is a refusal with the bound in the message.
  (let ((caught (handler-case (progn (validate-wave (make-wave :samples 32000) 1) nil)
                  (error (condition) (princ-to-string condition)))))
    (is (search "exceeds 1 seconds" caught))))

(test a-non-canonical-header-is-refused
  (flet ((refused-p (bytes)
           (let ((caught nil))
             (handler-case (validate-wave bytes 120)
               (error () (setf caught t)))
             caught)))
    ;; Wrong magic.
    (let ((bytes (make-wave)))
      (setf (aref bytes 0) (char-code #\X))
      (is (refused-p bytes)))
    ;; Wrong sample rate.
    (let ((bytes (make-wave)))
      (put-u32 bytes 24 44100)
      (is (refused-p bytes)))
    ;; Wrong bits per sample.
    (let ((bytes (make-wave)))
      (put-u16 bytes 34 8)
      (is (refused-p bytes)))
    ;; Inconsistent length fields.
    (let ((bytes (make-wave)))
      (put-u32 bytes 4 0)
      (is (refused-p bytes)))
    (let ((bytes (make-wave)))
      (put-u32 bytes 40 0)
      (is (refused-p bytes)))
    ;; An odd data length.
    (let ((bytes (make-array 47 :element-type '(unsigned-byte 8) :initial-element 0)))
      (is (refused-p bytes)))
    ;; Too short to be a header.
    (is (refused-p (make-array 10 :element-type '(unsigned-byte 8) :initial-element 0)))))

(test base64-round-trips-and-canonicality-is-exact
  (let ((bytes (vector 1 2 3 4 5)))
    (is (equal "AQIDBAU=" (base64-encode bytes)))
    (is (equalp bytes (base64-decode "AQIDBAU="))))
  (is (equal "" (base64-encode (make-array 0 :element-type '(unsigned-byte 8)))))
  ;; Non-canonical text is refused rather than silently decoded.
  (dolist (text '("AQIDBAU" "AQIDBAU==" "AQIDBAU= " "AQIDBAV=" "AQIDBAU=AQ"))
    (is (not (canonical-base64-p text))))
  (is (canonical-base64-p "AQIDBAU=")))

(test checked-audio-bounds-before-decoding
  ;; The encoded length is judged before any decode work.
  (let ((caught (handler-case (progn (checked-audio "AAAA" 2 1) nil)
                  (error (condition) (princ-to-string condition)))))
    (is (search "configured byte limit" caught)))
  ;; A canonical recording passes and answers its bytes.
  (let* ((wave (make-wave))
         (encoded (base64-encode wave)))
    ;; General vectors compare element-wise only with EQUALP.
    (is (equalp wave (checked-audio encoded 4194304 120))))
  ;; A recording longer than the duration bound is refused after decoding.
  (let ((caught nil))
    (handler-case (checked-audio (base64-encode (make-wave :samples 32000)) 4194304 1)
      (error () (setf caught t)))
    (is (not (null caught)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'speech-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness speech audio Common Lisp port~%"
            passed)
    (unless passed
      (error "The speech audio test suite failed."))
    passed))
