;;;; suite.lisp --- SenseVoice's input checks and download diagnostics

(in-package #:eikonal.harness.experimental.speech-to-text-sensevoice/tests)

(def-suite sensevoice-suite :description "SenseVoice input and download diagnostics.")

(in-suite sensevoice-suite)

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

(test the-language-hints-are-the-supported-six
  (is (equal '("auto" "zh" "en" "yue" "ja" "ko") +languages+)))

(test a-valid-recording-answers-its-duration
  (is (= 1 (validate-input (wav :seconds 1) "zh" 1000000)))
  (is (= 2 (validate-input (wav :seconds 2) "auto" 1000000))))

(test invalid-languages-and-oversized-audio-are-refused-first
  (handler-case
      (progn (validate-input (wav) "fr" 1000000) (is nil "expected a refusal"))
    (speech-input-error (condition)
      (is (equal "Unsupported SenseVoice language" (princ-to-string condition)))))
  (handler-case
      (progn (validate-input (wav :seconds 2) "en" 64000) (is nil "expected a refusal"))
    (speech-input-error (condition)
      (is (equal "Speech audio exceeds the worker byte limit" (princ-to-string condition))))))

(test a-malformed-recording-is-invalid-speech-wav
  (let ((octets (wav)))
    (setf (aref octets 0) (char-code #\X))
    (handler-case
        (progn (validate-input octets "en" 1000000) (is nil "expected a refusal"))
      (speech-input-error (condition)
        (is (equal "Invalid speech WAV" (princ-to-string condition))))))
  ;; A truncated recording is invalid too.
  (handler-case
      (progn (validate-input (subseq (wav) 0 30) "en" 1000000) (is nil "expected a refusal"))
    (speech-input-error (condition)
      (is (equal "Invalid speech WAV" (princ-to-string condition))))))

;;; ---------------------------------------------------------------------------
;;; Download diagnostics
;;; ---------------------------------------------------------------------------

(defun failure (&rest fields)
  fields)

(test recognized-codes-classify-by-category
  (is (equal "dns" (getf (classify-download-failure (failure :code "ENOTFOUND")) :reason)))
  (is (equal "dns" (getf (classify-download-failure (failure :code "EAI_AGAIN")) :reason)))
  (is (equal "timeout" (getf (classify-download-failure (failure :code "UND_ERR_HEADERS_TIMEOUT")) :reason)))
  (is (equal "certificate" (getf (classify-download-failure (failure :code "CERT_HAS_EXPIRED")) :reason)))
  (is (equal "storage" (getf (classify-download-failure (failure :code "ENOSPC")) :reason)))
  (is (equal "network" (getf (classify-download-failure (failure :code "ECONNRESET")) :reason)))
  ;; The recognized code is reported alongside the category.
  (let ((classified (classify-download-failure (failure :code "ENOSPC"))))
    (is (equal "ENOSPC" (getf classified :code))))
  ;; An unknown code stays unknown.
  (is (equal "unknown" (getf (classify-download-failure (failure :code "EWEIRD")) :reason))))

(test timeout-causes-are-recognized-by-name-and-flag
  (is (equal "timeout" (getf (classify-download-failure (failure :name "TimeoutError")) :reason)))
  (is (equal "timeout" (getf (classify-download-failure (failure :timeout t)) :reason)))
  ;; A code would otherwise classify as network; the timeout class wins where it is
  ;; reached first.
  (is (equal "timeout"
             (getf (classify-download-failure (failure :timeout t :code "ECONNRESET")) :reason))))

(test the-walker-visits-causes-and-aggregates-once
  (let ((classified (classify-download-failure
                     (failure :message "outer"
                              :cause (failure :message "inner" :code "ECONNREFUSED")))))
    (is (equal "network" (getf classified :reason))))
  (let ((classified (classify-download-failure
                     (failure :message "aggregate"
                              :errors (vector (failure :message "one")
                                              (failure :code "ENOTFOUND"))))))
    (is (equal "dns" (getf classified :reason))))
  ;; A `fetch failed' TypeError is the generic network category.
  (is (equal "network" (getf (classify-download-failure
                              (failure :name "TypeError" :message "fetch failed"))
                             :reason)))
  ;; Anything that is not a failure at all is unknown.
  (is (equal "unknown" (getf (classify-download-failure "not a failure") :reason))))

(test the-preparation-error-words-its-diagnostics
  (let ((condition (make-condition
                    'speech-download-error
                    :download (list "resource" "model.bin" "source" "https://example.com/model.bin"
                                    "reason" "dns" "code" "ENOTFOUND"))))
    (is (equal "Unable to prepare model.bin from https://example.com/model.bin: dns (ENOTFOUND)"
               (princ-to-string condition))))
  (let ((condition (make-condition
                    'speech-download-error
                    :download (list "resource" "model.bin" "source" "https://example.com/model.bin"
                                    "reason" "http" "status" 503))))
    (is (equal "Unable to prepare model.bin from https://example.com/model.bin: http (HTTP 503)"
               (princ-to-string condition)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'sensevoice-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness SenseVoice Common Lisp port~%"
            passed)
    (unless passed
      (error "The SenseVoice test suite failed."))
    passed))
