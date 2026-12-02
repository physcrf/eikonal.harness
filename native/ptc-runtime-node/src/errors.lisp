;;;; errors.lisp --- the refusals the Node provider decisions author
;;;;
;;;; Port of the bare `throw new Error(...)' sites in
;;;; `packages/ptc-runtime/ptc-runtime-node/src/config.ts' and `channel.ts'.  The
;;;; original carries one untagged platform error for every one of them, so the
;;;; classes are new information rather than a ported shape; each report keeps the
;;;; wording the original interpolated, because that is what the ported tests
;;;; search for.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of this module's own
;;;;     NODE-CONFIG-ERROR, CHANNEL-FRAME-ERROR, and CHANNEL-OUTPUT-LIMIT-ERROR
;;;;     carry `:invalid-config', `:invalid-frame', and `:output-limit', and a
;;;;     caller routes on the code rather than on a report's wording.  The base
;;;;     carries the rendered sentence in a slot, the same reading
;;;;     EIKONAL.HARNESS.NATIVE.SESSION-QUERY's SESSION-QUERY-ERROR records for a
;;;;     boundary whose original only ever spelled a message.
;;;;   The sentence is reproduced verbatim
;;;;     The original interpolates the bound and the queued total into the text;
;;;;     the helpers below format the same text, so a caller that logged the
;;;;     original's message logs the port's without a change.

(in-package #:eikonal.harness.native.ptc-runtime-node)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition ptc-runtime-node-error (error)
  ((code :initarg :code :reader ptc-runtime-node-error-code)
   (message-text :initarg :message-text :reader ptc-runtime-node-error-message))
  (:documentation
   "Base for every refusal the Node PTC provider decisions author themselves.

CODE is the stable machine-readable tag — `:invalid-config', `:invalid-frame',
`:output-limit' — and is what a caller routes on.  MESSAGE-TEXT is the sentence
the original threw, rendered at the signal site so the ported diagnostics read
the same.")
  (:report (lambda (condition stream)
             (write-string (ptc-runtime-node-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; The families
;;; ---------------------------------------------------------------------------

(define-condition node-config-error (ptc-runtime-node-error)
  ()
  (:default-initargs :code :invalid-config)
  (:documentation
   "One deployment bound is unusable: non-positive, outside the timer range, or
the wrong type for the frame or count it configures.

The original validates the whole merged configuration and throws at the first
member that fails, naming it in the message; the message slot carries that
sentence unchanged."))

(define-condition channel-frame-error (ptc-runtime-node-error)
  ()
  (:default-initargs :code :invalid-frame)
  (:documentation
   "A control frame is empty, above its byte ceiling, or not UTF-8 JSON.

Both the encoder and the decoder refuse the same conditions on the same
contract, so one class covers them; the message says which arm refused."))

(define-condition channel-output-limit-error (ptc-runtime-node-error)
  ()
  (:default-initargs :code :output-limit)
  (:documentation
   "The write queue would cross its queued-bytes ceiling.

A script that logs faster than the peer reads must be stopped rather than
buffered without bound, which is the contract the queue enforces."))

;;; ---------------------------------------------------------------------------
;;; Signal helpers
;;; ---------------------------------------------------------------------------

(defun %config-fail (control &rest arguments)
  "Signal NODE-CONFIG-ERROR with the original's `ptc-runtime-node:' sentence."
  (error 'node-config-error
         :message-text (format nil "ptc-runtime-node: ~a"
                               (apply #'format nil control arguments))))

(defun %frame-fail (control &rest arguments)
  "Signal CHANNEL-FRAME-ERROR with ARGUMENTS formatted into CONTROL."
  (error 'channel-frame-error
         :message-text (apply #'format nil control arguments)))

(defun %output-limit-fail (control &rest arguments)
  "Signal CHANNEL-OUTPUT-LIMIT-ERROR with ARGUMENTS formatted into CONTROL."
  (error 'channel-output-limit-error
         :message-text (apply #'format nil control arguments)))
