;;;; stream-security.lisp --- authenticating a forwarded stream and bounding the helper's tables
;;;;
;;;; Port of `packages/ssh/ssh/src/stream-security.ts' and the two table bounds of `protocol.ts' /
;;;; `helper.ts`: a forwarded socket is authenticated with a per-stream 256-bit pre-shared key, so a
;;;; remote pathname that gets replaced cannot redirect a stream; and the helper's process and text
;;;; stream tables have hard ceilings, because everything in them holds a remote descriptor.
;;;;
;;;; Differences from the original:
;;;;   The key is decoded, not passed on
;;;;     Node's `Buffer.from(capability, "hex")' silently drops malformed trailing characters, so a
;;;;     63-character capability would authenticate with a truncated key.  The port validates the
;;;;     hex first and answers exactly 32 octets.
;;;;   The TLS profile is data
;;;;     `+SSH-STREAM-TLS-OPTIONS+' states the one PSK suite and the single TLS version; there is no
;;;;     certificate fallback, which is the property the original relies on.

(in-package #:eikonal.harness.native.ssh)

(alexandria:define-constant +ssh-max-process-handles+ 128
  :test #'equalp
  :documentation "One helper's process table ceiling.")

(alexandria:define-constant +ssh-max-text-streams+ 128
  :test #'equalp
  :documentation "One helper's text stream table ceiling.")

(alexandria:define-constant +ssh-stream-tls-options+ '(:ciphers "PSK-AES256-GCM-SHA384"
    :min-version "TLSv1.2"
    :max-version "TLSv1.2"
    :reject-unauthorized t
    :identity "dsh-stream")
  :test #'equalp
  :documentation "The TLS profile a forwarded stream authenticates under.

The cipher list is a **single PSK suite**: there is no certificate or anonymous suite to fall back
to, so a peer that cannot prove knowledge of the per-stream key cannot connect at all.")

(defun %hex-digit-p (character)
  (let ((code (char-code character)))
    (or (<= #x30 code #x39) (<= #x61 code #x66) (<= #x41 code #x46))))

(defun stream-capability-key (capability)
  "CAPABILITY as the 32-octet pre-shared key it names, refusing anything else.

The check is not pedantry: a decoder that skips malformed characters would authenticate a stream
with a truncated key, and the caller would believe the strong key was in use."
  (unless (and (stringp capability) (= (length capability) 64)
               (every #'%hex-digit-p capability))
    (%fail "stream capability must be a 256-bit key encoded as 64 hexadecimal characters"))
  (let ((key (make-array 32 :element-type '(unsigned-byte 8))))
    (dotimes (index 32 key)
      (setf (aref key index)
            (parse-integer capability :start (* index 2) :end (+ (* index 2) 2) :radix 16)))))

(defun validate-stream-authentication (capability timeout-ms)
  "The authentication parameters a forwarded stream needs, or a refusal.

A deadline is required: without one a peer that accepts the socket and then says nothing would hold
the descriptor for as long as the connection lives."
  (unless (and (integerp timeout-ms) (plusp timeout-ms))
    (%fail "stream authentication deadline must be a positive integer"))
  (list :key (stream-capability-key capability)
        :timeout-ms timeout-ms
        :identity (getf +ssh-stream-tls-options+ :identity)))

(alexandria:define-constant +ssh-stream-authentication-failures+ '(("closed" . "SSH stream closed during authentication")
    ("timeout" . "SSH stream authentication timed out"))
  :test #'equalp
  :documentation "The failure texts an authentication may report, by kind.")

(defun stream-authentication-failure (kind)
  "The text a failed authentication reports for KIND."
  (or (cdr (assoc kind +ssh-stream-authentication-failures+ :test #'equal))
      (%fail "unknown stream authentication failure ~s" kind)))

(defun assert-process-handle-budget (count limit)
  "Refuse a process table that has reached LIMIT, answering the count.

The message is the helper's own wording: a caller that retries on capacity must recognize it."
  (when (>= count limit)
    (%fail "SSH process capacity unavailable"))
  count)

(defun assert-text-stream-budget (count)
  "Refuse a text stream table that has reached its ceiling."
  (when (>= count +ssh-max-text-streams+)
    (%fail "SSH text stream limit reached"))
  count)
