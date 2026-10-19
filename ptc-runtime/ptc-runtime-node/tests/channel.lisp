;;;; channel.lisp --- the control channel's frames

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime-node/tests)

(in-suite ptc-runtime-node-suite)

(defun refusal-of-1 (thunk)
  "The report THUNK signalled, or NIL — a local name so this file reads as one refusal helper."
  (eikonal.harness.util.test-support:refusal-of thunk))

;;; ---------------------------------------------------------------------------
;;; Encoding
;;;

(test a-frame-prefixes-its-utf-8-body-length
  (let* ((message (list "jsonrpc" "2.0" "method" "ping"))
         (frame (encode-channel-message message 1024))
         (declared (+ (ash (aref frame 0) 24) (ash (aref frame 1) 16)
                      (ash (aref frame 2) 8) (aref frame 3)))
         (body (subseq frame +channel-header-bytes+)))
    (is (= (length body) declared))
    (is (equal "ping" (eikonal.harness.util.json:json-object-field
                       (eikonal.harness.util.json:json-parse
                        (sb-ext:octets-to-string body :external-format :utf-8))
                       "method")))))

(test a-frame-above-the-ceiling-is-refused
  (is (search "control frame exceeds 4 bytes or is empty"
              (refusal-of-1 (lambda () (encode-channel-message (list "long" (make-string 20))
                                                                4))))))

;;; ---------------------------------------------------------------------------
;;; Decoding
;;;

(test a-frame-split-across-chunks-decodes-once
  (let* ((decoder (make-frame-decoder :max-bytes 1024))
         (frame (encode-channel-message (list "id" 1) 1024))
         (split (floor (length frame) 2)))
    (is (null (frame-decoder-push decoder (subseq frame 0 split))))
    (let ((decoded (frame-decoder-push decoder (subseq frame split))))
      (is (= 1 (length decoded)))
      (is (= 1 (eikonal.harness.util.json:json-object-field (getf (first decoded) :message) "id")))
      (is (= (- (length frame) +channel-header-bytes+) (getf (first decoded) :bytes))))))

(test two-frames-in-one-chunk-decode-in-order
  (let* ((decoder (make-frame-decoder :max-bytes 1024))
         (chunk (concatenate '(vector (unsigned-byte 8))
                             (encode-channel-message (list "id" 1) 1024)
                             (encode-channel-message (list "id" 2) 1024)))
         (decoded (frame-decoder-push decoder chunk)))
    (is (= 2 (length decoded)))
    (is (= 1 (eikonal.harness.util.json:json-object-field (getf (first decoded) :message) "id")))
    (is (= 2 (eikonal.harness.util.json:json-object-field (getf (second decoded) :message) "id")))))

(test an-empty-or-oversized-frame-is-a-protocol-failure
  ;; A declared length of zero is refused.
  (let ((decoder (make-frame-decoder :max-bytes 1024)))
    (is (search "or is empty"
                (refusal-of-1 (lambda ()
                                (frame-decoder-push decoder
                                                    (vector 0 0 0 0)))))))
  ;; A length above the ceiling is refused before any body arrives.
  (let ((decoder (make-frame-decoder :max-bytes 8)))
    (is (search "control frame exceeds 8 bytes"
                (refusal-of-1 (lambda ()
                                (frame-decoder-push decoder
                                                    (vector 0 0 0 9))))))))

(test a-body-that-is-not-json-is-a-protocol-failure
  (let* ((decoder (make-frame-decoder :max-bytes 64))
         (body (octets "not json"))
         (frame (concatenate '(vector (unsigned-byte 8))
                             (make-array 4 :element-type '(unsigned-byte 8)
                                           :initial-contents (list 0 0 0 (length body)))
                             body)))
    (is (search "not valid JSON" (refusal-of-1 (lambda () (frame-decoder-push decoder frame)))))))

;;; ---------------------------------------------------------------------------
;;; The write queue
;;;

(test the-write-queue-enforces-its-ceiling
  (let ((queue (make-channel-write-queue 10)))
    (is (= 4 (channel-queue-write queue 4)))
    (is (= 9 (channel-queue-write queue 5)))
    ;; The next frame would cross the ceiling.
    (is (search "control output exceeds 10 queued bytes"
                (refusal-of-1 (lambda () (channel-queue-write queue 2)))))
    ;; Completing a write frees room again.
    (is (= 5 (channel-complete-write queue 4)))
    (is (= 7 (channel-queue-write queue 2)))))
