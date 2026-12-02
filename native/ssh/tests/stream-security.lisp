;;;; stream-security.lisp --- capabilities and table bounds

(in-package #:eikonal.harness.native.ssh/tests)

(in-suite ssh-suite)

(defparameter +key-hex+ (format nil "~{~2,'0x~}" (loop for index from 0 below 32 collect index)))

;;; ---------------------------------------------------------------------------
;;; The capability key
;;;

(test a-capability-decodes-to-exactly-thirty-two-octets
  (let ((key (stream-capability-key +key-hex+)))
    (is (= 32 (length key)))
    (is (= 0 (aref key 0)))
    (is (= 31 (aref key 31))))
  ;; Hex digits may be upper or lower case.
  (is (= 32 (length (stream-capability-key (string-upcase +key-hex+))))))

(test a-capability-that-is-not-a-256-bit-key-is-refused
  ;; A truncated or overlong key, a non-hex character, and a non-string are all refused — the
  ;; failure this guards is a decoder that would silently authenticate with a truncated key.
  (is (refusal-of (lambda () (stream-capability-key (subseq +key-hex+ 0 62)))))
  (is (refusal-of (lambda () (stream-capability-key (concatenate 'string +key-hex+ "00")))))
  (is (refusal-of (lambda () (stream-capability-key (substitute #\z #\0 +key-hex+)))))
  (is (refusal-of (lambda () (stream-capability-key 42)))))

;;; ---------------------------------------------------------------------------
;;; Authentication parameters
;;;

(test authenticated-streams-carry-a-key-a-deadline-and-an-identity
  (let ((parameters (validate-stream-authentication +key-hex+ 5000)))
    (is (= 32 (length (getf parameters :key))))
    (is (= 5000 (getf parameters :timeout-ms)))
    (is (equal "dsh-stream" (getf parameters :identity))))
  ;; A deadline is required: without one a silent peer holds the descriptor forever.
  (is (refusal-of (lambda () (validate-stream-authentication +key-hex+ 0))))
  (is (refusal-of (lambda () (validate-stream-authentication +key-hex+ nil)))))

(test the-tls-profile-has-no-certificate-fallback
  (is (equal "PSK-AES256-GCM-SHA384" (getf +ssh-stream-tls-options+ :ciphers)))
  (is (equal "TLSv1.2" (getf +ssh-stream-tls-options+ :min-version)))
  (is (equal "TLSv1.2" (getf +ssh-stream-tls-options+ :max-version)))
  (is (eq t (getf +ssh-stream-tls-options+ :reject-unauthorized))))

(test authentication-failures-carry-the-helpers-wording
  (is (equal "SSH stream closed during authentication"
             (stream-authentication-failure "closed")))
  (is (equal "SSH stream authentication timed out"
             (stream-authentication-failure "timeout"))))

;;; ---------------------------------------------------------------------------
;;; Table bounds
;;;

(test the-process-table-ceiling
  (is (zerop (assert-process-handle-budget 0 +ssh-max-process-handles+)))
  (is (search "SSH process capacity unavailable"
              (refusal-of (lambda () (assert-process-handle-budget
                                      +ssh-max-process-handles+ +ssh-max-process-handles+))))))

(test the-text-stream-table-ceiling
  (is (zerop (assert-text-stream-budget 0)))
  (is (search "SSH text stream limit reached"
              (refusal-of (lambda () (assert-text-stream-budget +ssh-max-text-streams+))))))
