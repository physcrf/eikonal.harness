;;;; input.lisp --- SenseVoice's language support and input failures
;;;;
;;;; Port of `packages/experimental/speech-to-text-sensevoice/src/input.ts':
;;;; language hints accepted by both the provider metadata and native inference,
;;;; and the checks a recording passes before the recognizer is touched.

(in-package #:eikonal.harness.experimental.speech-to-text-sensevoice)

(define-condition speech-input-error (error)
  ((message :initarg :message :reader speech-input-error-message))
  (:report (lambda (condition stream)
             (write-string (speech-input-error-message condition) stream)))
  (:documentation
   "A request rejected before native inference; the loaded worker remains reusable."))

(defparameter +languages+ '("auto" "zh" "en" "yue" "ja" "ko")
  "Language hints accepted by both provider metadata and native inference.")

(defun validate-input (audio language max-audio-bytes)
  "Validate a recording before touching the native recognizer.

AUDIO is untrusted WAV octets, LANGUAGE the requested hint, and MAX-AUDIO-BYTES the
configured worker byte limit.  Answers the validated duration in seconds; an invalid
input signals SPEECH-INPUT-ERROR."
  (unless (member language +languages+ :test #'equal)
    (error 'speech-input-error :message "Unsupported SenseVoice language"))
  (when (> (length audio) max-audio-bytes)
    (error 'speech-input-error :message "Speech audio exceeds the worker byte limit"))
  (handler-case
      (validate-wave audio (/ max-audio-bytes 32000))
    (error ()
      (error 'speech-input-error :message "Invalid speech WAV"))))
