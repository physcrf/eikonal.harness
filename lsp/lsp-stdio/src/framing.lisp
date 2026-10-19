;;;; framing.lisp --- LSP base-protocol framing
;;;;
;;;; Port of `packages/lsp/lsp-stdio/src/framing.ts': `Content-Length`-delimited JSON-RPC over
;;;; a byte stream, with the two bounds that keep a hostile or broken server from growing the
;;;; buffer without end.
;;;;
;;;; Differences from the original:
;;;;   The decoder owns an octet vector
;;;;     The original concatenates Node Buffers.  Here the pending bytes live in one adjustable
;;;;     octet vector and are compacted as messages are consumed, which is the same buffer
;;;;     without the copying.
;;;;   A message is answered as its parsed plist
;;;;     Bodies are read with the port's JSON parser, so a plugin-owned member survives as the
;;;;     string-keyed plist it is.

(in-package #:eikonal.harness.lsp.lsp-stdio)

(defparameter +max-header-bytes+ 65536
  "Cap on the header section, so a server that never sends the separator cannot grow without end.")

(defparameter +header-separator+ (vector 13 10 13 10)
  "The header/body separator, `\\r\\n\\r\\n', as octets.")

(defun encode-message (message)
  "MESSAGE framed as `Content-Length: N\\r\\n\\r\\n<utf-8 json>' text.

The length counts **bytes**, not characters: a message holding non-ASCII text would otherwise
be truncated by the server at the first multibyte character."
  (let* ((body (eikonal.harness.util.json:json-stringify message))
         (octets (sb-ext:string-to-octets body :external-format :utf-8)))
    (concatenate 'string
                 (format nil "Content-Length: ~a~c~c~c~c" (length octets) #\Return #\Newline
                         #\Return #\Newline)
                 body)))

;;; ---------------------------------------------------------------------------
;;; The decoder
;;;;

(defstruct (message-decoder (:constructor %make-message-decoder (max-message-bytes)))
  (max-message-bytes (error "a maximum message size is required") :read-only t)
  (buffer (eikonal.harness.util.buffer:make-byte-buffer)))

(defun make-message-decoder (&key max-message-bytes)
  "A decoder that refuses any single framed body larger than MAX-MESSAGE-BYTES."
  (%make-message-decoder max-message-bytes))

(defun %header-text (buffer end)
  "BUFFER's first END octets as ASCII text."
  (sb-ext:octets-to-string (eikonal.harness.util.buffer:buffer-contents buffer :start 0 :end end)
                           :external-format :ascii))

(defun %content-length (header-text)
  "The `Content-Length' HEADER-TEXT states, refusing a missing or non-numeric one."
  (with-input-from-string (stream header-text)
    (loop for line = (read-line stream nil nil)
          while line
          do (let ((colon (position #\: line)))
               (when colon
                 (let ((name (string-trim '(#\Space #\Tab #\Return)
                                          (subseq line 0 colon))))
                   (when (string-equal name "content-length")
                     (let* ((value (string-trim '(#\Space #\Tab #\Return)
                                                (subseq line (1+ colon))))
                            (parsed (handler-case (parse-integer value)
                                      (error () nil))))
                       (unless (and parsed (not (minusp parsed)))
                         (error "invalid Content-Length header: ~s" line))
                       (return-from %content-length parsed)))))))
    (error "LSP header block missing Content-Length: ~s" header-text)))

(defun %consume (decoder count)
  "Drop COUNT octets from DECODER's buffer."
  (eikonal.harness.util.buffer:buffer-drop-prefix (message-decoder-buffer decoder) count))

(defun %next-message (decoder)
  "The next complete message from DECODER, or `:incomplete'."
  (let* ((buffer (message-decoder-buffer decoder))
         (length (eikonal.harness.util.buffer:buffer-length buffer))
         (separator (eikonal.harness.util.buffer:buffer-find-sequence buffer +header-separator+)))
    (unless separator
      (when (> length +max-header-bytes+)
        (error "LSP header exceeded ~a bytes without a terminator" +max-header-bytes+))
      (return-from %next-message :incomplete))
    (when (> separator +max-header-bytes+)
      (error "LSP header exceeded ~a bytes" +max-header-bytes+))
    (let* ((header-text (%header-text buffer separator))
           (content-length (%content-length header-text))
           (body-start (+ separator (length +header-separator+))))
      (when (> content-length (message-decoder-max-message-bytes decoder))
        (error "LSP message length ~a exceeds the ~a-byte limit"
               content-length (message-decoder-max-message-bytes decoder)))
      (when (< length (+ body-start content-length))
        (return-from %next-message :incomplete))
      (let ((body (sb-ext:octets-to-string
                   (eikonal.harness.util.buffer:buffer-contents buffer :start body-start
                                                    :end (+ body-start content-length))
                   :external-format :utf-8)))
        (%consume decoder (+ body-start content-length))
        (handler-case (eikonal.harness.util.json:json-parse body)
          (error (condition)
            (error "LSP message body was not valid JSON: ~a" condition)))))))

(defun message-decoder-push (decoder chunk)
  "CHUNK appended to DECODER, answering every message body now complete, in arrival order.

CHUNK is an octet vector.  A chunk may end mid-header or mid-body; the decoder answers
`:incomplete' for that piece and resumes where it stopped on the next push, which is what a
byte stream requires."
  (eikonal.harness.util.buffer:buffer-append (message-decoder-buffer decoder) chunk)
  (let ((messages '()))
    (loop for message = (%next-message decoder)
          until (eq message :incomplete)
          do (push message messages))
    (nreverse messages)))
