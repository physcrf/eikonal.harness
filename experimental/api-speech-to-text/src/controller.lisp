;;;; controller.lisp --- the authenticated speech request's pure checks
;;;;
;;;; Port of `packages/experimental/api-speech-to-text/src/index.ts' minus the
;;;; Remote decorators: the controller's limits, the canonical-base64 admission,
;;;; the recording check, and the catalog shape.
;;;;
;;;; Differences from the original:
;;;;   A refusal is a condition with a Remote error's code and metadata
;;;;     `RemoteError' becomes SPEECH-REMOTE-ERROR, whose code is the wire
;;;;     `speech/invalid-audio' or `speech/transcription-failed' string.
;;;;   The provider call is the caller's
;;;;     `speechToText.transcribe' needs a live provider; DECODE-SPEECH-AUDIO stops
;;;;     at the validated octets, and SPEECH-CATALOG projects a snapshot.

(in-package #:eikonal.harness.experimental.api-speech-to-text)

(define-condition speech-remote-error (error)
  ((code :initarg :code :reader speech-remote-error-code)
   (message :initarg :message :reader speech-remote-error-message)
   (meta :initarg :meta :initform '() :reader speech-remote-error-meta))
  (:report (lambda (condition stream)
             (write-string (speech-remote-error-message condition) stream)))
  (:documentation
   "A refusal carrying the code and metadata a Remote error publishes."))

(defparameter +default-max-audio-bytes+ (* 4 1024 1024)
  "Default maximum decoded WAV bytes per request.")

(defparameter +default-max-duration-seconds+ 120
  "Default maximum PCM recording duration in seconds.")

(defstruct (speech-controller-config
            (:constructor make-speech-controller-config
                (&key (max-audio-bytes +default-max-audio-bytes+)
                      (max-duration-seconds +default-max-duration-seconds+))))
  "Limits applied before decoding or calling a provider."
  (max-audio-bytes +default-max-audio-bytes+ :read-only t)
  (max-duration-seconds +default-max-duration-seconds+ :read-only t))

(defun resolve-speech-controller-config (config)
  "Validate CONFIG: a natural byte ceiling of at least 46 and a duration of at least 1."
  (let ((max-audio (or (getf config :max-audio-bytes) +default-max-audio-bytes+))
        (max-duration (or (getf config :max-duration-seconds) +default-max-duration-seconds+)))
    (unless (and (integerp max-audio) (>= max-audio 46))
      (error "maxAudioBytes must be a natural number of at least 46"))
    (unless (and (realp max-duration) (>= max-duration 1))
      (error "maxDurationSeconds must be at least 1"))
    (make-speech-controller-config :max-audio-bytes max-audio
                                   :max-duration-seconds max-duration)))

(defun %invalid-audio ()
  (error 'speech-remote-error
         :code "speech/invalid-audio"
         :message "Audio is invalid or exceeds the configured byte limit"
         :meta (list :reason "encoding-or-size")))

(defun decode-speech-audio (encoded config)
  "Admit one base64 recording and answer its validated octets.

ENCODED is the request's `audioBase64' and CONFIG the controller's limits.  A
request too large for the ceiling, a non-canonical encoding, a recording past the
byte limit, or an invalid WAV all become `speech/invalid-audio'; a later failure
would be `speech/transcription-failed'."
  (let ((max-audio (speech-controller-config-max-audio-bytes config)))
    (when (> (length encoded) (* 4 (ceiling max-audio 3)))
      (%invalid-audio))
    (let ((audio (handler-case (base64-to-bytes encoded)
                   (error () (%invalid-audio)))))
      (handler-case
          (progn
            ;; The decoded form must re-encode to exactly what arrived.
            (unless (equal (bytes-to-base64 audio) encoded)
              (error "Audio must use canonical base64 encoding"))
            (when (> (length audio) max-audio)
              (error "Audio exceeds the configured byte limit"))
            (validate-wave audio (speech-controller-config-max-duration-seconds config))
            audio)
        (error (condition)
          (error 'speech-remote-error
                 :code "speech/invalid-audio"
                 :message "Audio is invalid or exceeds the configured byte limit"
                 :meta (list :reason "encoding-or-size" :detail (princ-to-string condition))))))))

(defun speech-catalog (selection config)
  "The provider choices plus the recording limits, without preparing a recognizer."
  (append (speech-snapshot selection)
          (list :max-audio-bytes (speech-controller-config-max-audio-bytes config)
                :max-duration-seconds (speech-controller-config-max-duration-seconds config))))
