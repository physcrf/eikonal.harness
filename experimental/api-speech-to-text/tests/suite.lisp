;;;; suite.lisp --- the speech request's admission checks

(in-package #:eikonal.harness.experimental.api-speech-to-text/tests)

(def-suite api-speech-suite :description "The speech request's admission checks.")

(in-suite api-speech-suite)

(defun put-u16le (octets offset value)
  (setf (aref octets offset) (logand value #xff)
        (aref octets (1+ offset)) (logand (ash value -8) #xff)))

(defun put-u32le (octets offset value)
  (setf (aref octets offset) (logand value #xff)
        (aref octets (+ offset 1)) (logand (ash value -8) #xff)
        (aref octets (+ offset 2)) (logand (ash value -16) #xff)
        (aref octets (+ offset 3)) (logand (ash value -24) #xff)))

(defun wav (&key (seconds 1))
  (let* ((data-bytes (* 32000 seconds))
         (total (+ 44 data-bytes))
         (octets (make-array total :element-type '(unsigned-byte 8) :initial-element 0)))
    (replace octets (map 'vector #'char-code "RIFF") :start1 0 :end1 4)
    (put-u32le octets 4 (- total 8))
    (replace octets (map 'vector #'char-code "WAVE") :start1 8 :end1 12)
    (replace octets (map 'vector #'char-code "fmt ") :start1 12 :end1 16)
    (put-u32le octets 16 16)
    (put-u16le octets 20 1)
    (put-u16le octets 22 1)
    (put-u32le octets 24 16000)
    (put-u32le octets 28 32000)
    (put-u16le octets 32 2)
    (put-u16le octets 34 16)
    (replace octets (map 'vector #'char-code "data") :start1 36 :end1 40)
    (put-u32le octets 40 data-bytes)
    octets))

(defun encoded-wav (&key (seconds 1))
  (bytes-to-base64 (wav :seconds seconds)))

(test the-config-defaults-and-limits
  (let ((config (resolve-speech-controller-config '())))
    (is (= +default-max-audio-bytes+ (speech-controller-config-max-audio-bytes config)))
    (is (= +default-max-duration-seconds+ (speech-controller-config-max-duration-seconds config))))
  (is (= 46 (speech-controller-config-max-audio-bytes
             (resolve-speech-controller-config (list :max-audio-bytes 46)))))
  (signals error (resolve-speech-controller-config (list :max-audio-bytes 45)))
  (signals error (resolve-speech-controller-config (list :max-audio-bytes 1.5)))
  (signals error (resolve-speech-controller-config (list :max-duration-seconds 0)))
  (signals error (resolve-speech-controller-config (list :max-duration-seconds 0.5))))

(test a-canonical-recording-is-admitted
  (let ((config (resolve-speech-controller-config '())))
    (is (equalp (wav) (decode-speech-audio (encoded-wav) config)))))

(test every-refusal-is-speech-invalid-audio
  (flet ((refused (encoded &optional (config (resolve-speech-controller-config '())))
           (handler-case (progn (decode-speech-audio encoded config) nil)
             (speech-remote-error (condition)
               (list (speech-remote-error-code condition) (speech-remote-error-meta condition))))))
    ;; Longer than the encoding of the byte ceiling.
    (let ((too-long (make-string (+ 8 (* 4 (ceiling +default-max-audio-bytes+ 3)))
                                 :initial-element #\A)))
      (is (equal "speech/invalid-audio" (first (refused too-long)))))
    ;; Not base64 at all.
    (is (equal "speech/invalid-audio" (first (refused "not base64!"))))
    ;; Non-canonical padding.
    (is (equal "speech/invalid-audio" (first (refused (concatenate 'string (encoded-wav) "=")))))
    ;; Canonical base64 that is not a WAV.
    (is (equal "speech/invalid-audio" (first (refused (bytes-to-base64 (make-array 100 :element-type '(unsigned-byte 8)))))))
    ;; A valid WAV past the byte limit.
    (let ((small (resolve-speech-controller-config (list :max-audio-bytes 1000 :max-duration-seconds 120))))
      (is (equal "speech/invalid-audio" (first (refused (encoded-wav) small)))))
    ;; A recording past the duration ceiling.
    (let ((short (resolve-speech-controller-config (list :max-duration-seconds 1))))
      (is (equal "speech/invalid-audio" (first (refused (encoded-wav :seconds 2) short)))))
    ;; The metadata names the reason.
    (let ((meta (second (refused "not base64!"))))
      (is (equal "encoding-or-size" (getf meta :reason))))))

(test the-catalog-pairs-the-snapshot-with-the-limits
  (let* ((selection (make-speech-selection
                     :providers (list (make-speech-provider :id "sensevoice" :name "SenseVoice"
                                                            :languages '("auto" "zh")))
                     :default-provider "sensevoice" :language "auto"))
         (config (resolve-speech-controller-config '()))
         (catalog (speech-catalog selection config)))
    (is (= 1 (length (getf catalog :providers))))
    (is (equal "sensevoice" (getf (getf catalog :selection) :provider-id)))
    (is (= +default-max-audio-bytes+ (getf catalog :max-audio-bytes)))
    (is (= +default-max-duration-seconds+ (getf catalog :max-duration-seconds)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'api-speech-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness speech API Common Lisp port~%"
            passed)
    (unless passed
      (error "The speech API test suite failed."))
    passed))
