;;;; wave.lisp --- the canonical PCM WAV check
;;;;
;;;; Port of `packages/experimental/speech-to-text/src/wave.ts' and the encoding limits in
;;;; `packages/experimental/api-speech-to-text/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   Bytes are a vector
;;;;     `VALIDATE-WAVE' takes an octet vector and reads its little-endian fields directly,
;;;;     which is what `Buffer' did.
;;;;   The base64 codec is here
;;;;     The controller decodes and re-encodes to prove the text was canonical; this port
;;;;     carries the codec because no library dependency is taken for one alphabet.

(in-package #:eikonal.harness.experimental.speech-to-text)

(defparameter +max-audio-bytes-default+ (* 4 1024 1024)
  "The default byte limit of one recording.")

(defparameter +max-duration-seconds-default+ 120
  "The default length limit of one recording.")

(defparameter +wav-message+
  "Audio must be a canonical 16 kHz mono PCM16 WAV recording"
  "The refusal a non-canonical recording answers.")

(defun %u16 (bytes offset)
  (logior (aref bytes offset) (ash (aref bytes (+ offset 1)) 8)))

(defun %u32 (bytes offset)
  (logior (aref bytes offset)
          (ash (aref bytes (+ offset 1)) 8)
          (ash (aref bytes (+ offset 2)) 16)
          (ash (aref bytes (+ offset 3)) 24)))

(defun %ascii-at-p (bytes offset text)
  (and (<= (+ offset (length text)) (length bytes))
       (loop for index from 0 below (length text)
             always (= (aref bytes (+ offset index)) (char-code (char text index))))))

(defun validate-wave (bytes max-duration-seconds)
  "BYTES validated as a canonical recording, answering its duration in seconds.

Every header field is checked against the one shape the browser produces: PCM, one
channel, 16 kHz, 16-bit, with both length fields agreeing with the actual size.  The
check runs before a provider is called, so nothing invalid is retained or forwarded."
  (unless (and (vectorp bytes)
               (>= (length bytes) 46)
               (%ascii-at-p bytes 0 "RIFF")
               (%ascii-at-p bytes 8 "WAVE")
               (%ascii-at-p bytes 12 "fmt ")
               (= (%u32 bytes 16) 16)
               (= (%u16 bytes 20) 1)
               (= (%u16 bytes 22) 1)
               (= (%u32 bytes 24) 16000)
               (= (%u32 bytes 28) 32000)
               (= (%u16 bytes 32) 2)
               (= (%u16 bytes 34) 16)
               (%ascii-at-p bytes 36 "data")
               (= (%u32 bytes 4) (- (length bytes) 8))
               (= (%u32 bytes 40) (- (length bytes) 44))
               (zerop (mod (- (length bytes) 44) 2)))
    (error +wav-message+))
  (let ((seconds (/ (- (length bytes) 44) 32000)))
    (when (> seconds max-duration-seconds)
      (error "Audio exceeds ~a seconds" max-duration-seconds))
    seconds))
