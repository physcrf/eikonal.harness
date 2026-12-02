;;;; channel.lisp --- the length-prefixed control channel
;;;;
;;;; Port of the decision half of `packages/ptc-runtime/ptc-runtime-node/src/channel.ts': frame
;;;; encoding and decoding with a 4-byte big-endian length, the two bounds (an empty or oversized
;;;; frame, and the queued-bytes ceiling), and the accounting a write queue keeps.
;;;;
;;;; Differences from the original:
;;;;   The stream is not here
;;;;     The original owns a Duplex and its events.  Frames are values here, so a decoder is fed
;;;;     octets and a writer's queue is a struct; the transport stays composition.
;;;;   A frame is a plist
;;;;     `(:message M :bytes N)' is what a decode answers, so a caller can account for bytes
;;;;     without re-measuring the frame.
;;;;   Refusals are native conditions
;;;;     An empty or oversized frame, a body that is not UTF-8 JSON, and the queued-bytes
;;;;     ceiling are CHANNEL-FRAME-ERROR and CHANNEL-OUTPUT-LIMIT-ERROR (see ERRORS.LISP);
;;;;     each report keeps the wording the original threw.

(in-package #:eikonal.harness.native.ptc-runtime-node)

(alexandria:define-constant +channel-header-bytes+ 4
  :test #'equalp
  :documentation "The big-endian length preamble every control frame carries.")

(defun encode-channel-message (message max-bytes)
  "MESSAGE framed as `(length . body)' octets.

The body is the UTF-8 JSON text, and the length prefix counts those bytes.  A message whose body
exceeds MAX-BYTES is refused before it reaches the stream: the peer would reject the frame
anyway, and writing it would spend the budget on a frame nobody can read."
  (let* ((text (eikonal.harness.util.json:json-stringify message))
         (body (sb-ext:string-to-octets text :external-format :utf-8))
         (length (length body)))
    (when (> length max-bytes)
      (%frame-fail "control frame exceeds ~a bytes or is empty" max-bytes))
    (let ((frame (make-array (+ +channel-header-bytes+ length)
                             :element-type '(unsigned-byte 8))))
      (setf (aref frame 0) (ldb (byte 8 24) length)
            (aref frame 1) (ldb (byte 8 16) length)
            (aref frame 2) (ldb (byte 8 8) length)
            (aref frame 3) (ldb (byte 8 0) length))
      (replace frame body :start1 +channel-header-bytes+)
      frame)))

;;; ---------------------------------------------------------------------------
;;; Decoding
;;;;

(defstruct (frame-decoder (:constructor %make-frame-decoder (max-bytes)))
  (max-bytes 0 :read-only t)
  (buffer (eikonal.harness.util.buffer:make-byte-buffer))
  (expected nil))

(defun make-frame-decoder (&key max-bytes)
  "A decoder that refuses an empty frame and any frame above MAX-BYTES."
  (%make-frame-decoder max-bytes))

(defun %header-length (buffer)
  "BUFFER's first four octets as a big-endian length."
  (let ((total 0))
    (loop for index from 0 below +channel-header-bytes+
          do (setf total (+ (ash total 8) (eikonal.harness.util.buffer:buffer-aref buffer index))))
    total))

(defun %shift (decoder count)
  "Drop COUNT octets from DECODER's buffer."
  (eikonal.harness.util.buffer:buffer-drop-prefix (frame-decoder-buffer decoder) count))

(defun frame-decoder-push (decoder chunk)
  "CHUNK appended to DECODER, answering every complete frame in arrival order.

Each answer is `(:message M :bytes N)'.  A chunk may end mid-header or mid-body; the decoder
resumes where it stopped.  An empty frame and one above the ceiling are protocol failures, and a
body that is not UTF-8 JSON is one too."
  (eikonal.harness.util.buffer:buffer-append (frame-decoder-buffer decoder) chunk)
  (let ((frames '()))
    (loop
      for length = (eikonal.harness.util.buffer:buffer-length (frame-decoder-buffer decoder))
      while (>= length +channel-header-bytes+)
      do (let ((declared (%header-length (frame-decoder-buffer decoder))))
           (when (or (zerop declared) (> declared (frame-decoder-max-bytes decoder)))
             (%frame-fail "control frame exceeds ~a bytes or is empty"
                          (frame-decoder-max-bytes decoder)))
           (when (< length (+ +channel-header-bytes+ declared))
             (return))
           (let* ((body (eikonal.harness.util.buffer:buffer-contents
                         (frame-decoder-buffer decoder)
                         :start +channel-header-bytes+
                         :end (+ +channel-header-bytes+ declared)))
                  (text (handler-case (sb-ext:octets-to-string body :external-format :utf-8)
                          (error () (%frame-fail "control frame body was not valid UTF-8"))))
                  (message (handler-case (eikonal.harness.util.json:json-parse text)
                             (error () (%frame-fail "control frame body was not valid JSON")))))
             (%shift decoder (+ +channel-header-bytes+ declared))
             (push (list :message message :bytes declared) frames))))
    (nreverse frames)))

;;; ---------------------------------------------------------------------------
;;; The write queue
;;;;

(defstruct (channel-write-queue (:constructor make-channel-write-queue (max-bytes)))
  "The bytes accepted but not yet written."
  (max-bytes 0 :read-only t)
  (queued 0))

(defun channel-queue-write (queue size)
  "Account SIZE as queued, refusing when it would cross the ceiling.

Frames are written through the stream in order, so the ceiling is on the sum: a script that logs
faster than the peer reads must be stopped, not buffered without bound."
  (let ((total (+ (channel-write-queue-queued queue) size)))
    (when (> total (channel-write-queue-max-bytes queue))
      (%output-limit-fail "control output exceeds ~a queued bytes"
                          (channel-write-queue-max-bytes queue)))
    (setf (channel-write-queue-queued queue) total)
    total))

(defun channel-complete-write (queue size)
  "Account SIZE as written, answering the remaining queued bytes."
  (setf (channel-write-queue-queued queue)
        (max 0 (- (channel-write-queue-queued queue) size))))
