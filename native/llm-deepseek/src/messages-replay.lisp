;;;; messages-replay.lisp --- native Messages thinking metadata
;;;;
;;;; Port of `protocols/messages/replay.ts`.  The Messages protocol signs its
;;;; thinking blocks, and a later turn that replays them has to carry the same
;;;; signature back.  The signature is adapter-private durable state, so it rides
;;;; in the replay envelope beside each emitted block rather than in the block
;;;; itself: the durable Harness blocks own all response text, and this metadata
;;;; is only what one protocol needs to reconstruct its own history.
;;;;
;;;;   replay block   (:type :text) (:type :reasoning [:signature "…"])
;;;;                  (:type :tool-call)
;;;;   envelope       (:response (:kind "deepseek-messages" :version 1
;;;;                               :model "…")
;;;;                   :blocks #(REPLAY-BLOCK…))
;;;;
;;;; The envelope's shape is EIKONAL.HARNESS.LLM.LLM's, and it reads it with GETF, so its
;;;; keys are keywords here rather than the strings a wire object uses.  That has
;;;; a consequence worth stating: this port's JSON writes a keyword key as its
;;;; downcased name and reads it back as a string, so an envelope that had been
;;;; through a JSON round trip would not be readable by GETF.  It degrades rather
;;;; than crashing, because every failure inside the validator is
;;;; INVALID_REPLAY_STATE and READ-REPLAY turns that into provider-neutral
;;;; content; the same is true of the envelope EIKONAL.HARNESS.LLM.LLM's own assembler
;;;; carries, and neither is fixed here.
;;;;
;;;; Three further differences from the original:
;;;;
;;;;   A replay block's type is compared by spelling
;;;;     The durable content block's tag is a keyword here, so the metadata's is
;;;;     too and the two compare with EQ while the envelope is in memory.  A
;;;;     value that arrived as the string its name spells validates as well,
;;;;     which is what makes the comparison survive the encoding above.
;;;;
;;;;   The signature field is optional-by-absence
;;;;     `signature?: string` has no undefined here; an absent key and one
;;;;     holding NIL read the same through REPLAY-BLOCK-SIGNATURE, which is
;;;;     harmless because a signature is never the empty string.
;;;;
;;;;   A degraded replay is reported through a callback
;;;;     `onDegrade(reason)` receives the diagnostic text and never any message
;;;;     content or signature, which is what keeps a warning from leaking
;;;;     durable conversation into a log.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun messages-object (value &optional (code "MALFORMED_RESPONSE"))
  "VALUE as a JSON object, or a failure naming CODE.

An array, a scalar, and null are all refused: a provider that sends a list where
an object belongs has stated something this reader cannot use, and the durable
reader has to refuse the same shapes."
  (if (eikonal.harness.util.json:json-object-p value)
      value
      (error (eikonal.harness.native.llm:make-llm-error
              "DeepSeek Messages expected a JSON object" code))))

(defun replay-block-type (block)
  "The kind BLOCK declares."
  (getf block :type))

(defun replay-block-signature (block)
  "The provider signature BLOCK carries, or NIL."
  (getf block :signature))

(defun messages-replay-state (model blocks)
  "Response metadata that does not duplicate the assistant text.

MODEL is the requested model identity and BLOCKS the metadata in emitted block
order.  The result is the versioned envelope the harness assembler persists."
  (list :response (list :kind "deepseek-messages" :version 1 :model model)
        :blocks blocks))

(defun %replay-type-spelling (value)
  "VALUE as the lowercase spelling one block kind is written with."
  (cond ((stringp value) (string-downcase value))
        ((symbolp value) (string-downcase (symbol-name value)))
        (t (string-downcase (princ-to-string value)))))

(defun %replay-kind-p (value)
  "Whether VALUE names one of the three block kinds this metadata describes."
  (member (%replay-type-spelling value) '("text" "reasoning" "tool-call") :test #'equal))

(defun %replay-failure (detail)
  "The INVALID_REPLAY_STATE failure one degraded replay is reported as."
  (error (eikonal.harness.native.llm:make-llm-error
          (format nil "DeepSeek Messages replay: ~a" detail)
          "INVALID_REPLAY_STATE")))

(defun %validate-replay (message model)
  "The replay blocks MESSAGE carries for MODEL, or NIL when it carries none.

A message whose source is not a model turn, or which carries no replay state, is
a foreign or a plain history message rather than a degraded one."
  (let ((source (eikonal.harness.native.llm:message-source message)))
    (when (or (not (eq (eikonal.harness.native.llm:message-source-kind source) :model))
              (null (eikonal.harness.native.llm:message-source-replay-state source)))
      (return-from %validate-replay nil))
    (let* ((envelope (messages-object (eikonal.harness.native.llm:message-source-replay-state source)
                                      "INVALID_REPLAY_STATE"))
           (response (messages-object (getf envelope :response) "INVALID_REPLAY_STATE"))
           (content (eikonal.harness.native.llm:message-content message))
           (blocks (getf envelope :blocks)))
      (unless (and (equal (getf response :kind) "deepseek-messages")
                   (eql (getf response :version) 1))
        (%replay-failure "unsupported kind or version"))
      (unless (equal (getf response :model) (eikonal.harness.native.llm:message-source-model source))
        (%replay-failure "model does not match assistant source model"))
      (unless (and (vectorp blocks) (= (length blocks) (length content)))
        (%replay-failure "block count mismatch"))
      (let ((validated '()))
        (loop for value across blocks
              for index from 0
              do (let* ((block (messages-object value "INVALID_REPLAY_STATE"))
                        (type (getf block :type))
                        (durable (eikonal.harness.native.llm:content-block-type (aref content index)))
                        (signature (getf block :signature)))
                   (unless (and (%replay-kind-p type)
                                (equal (%replay-type-spelling type)
                                       (%replay-type-spelling durable)))
                     (%replay-failure "block type mismatch"))
                   (when (and signature
                              (not (and (equal (%replay-type-spelling type) "reasoning")
                                        (stringp signature))))
                     (%replay-failure "invalid signature"))
                   (push (list* :type (intern (string-upcase (%replay-type-spelling type)) :keyword)
                                (when signature (list :signature signature)))
                         validated)))
        (if (equal (getf response :model) model)
            (coerce (nreverse validated) 'vector)
            nil)))))

(defun messages-read-replay (message model &optional on-degrade)
  "Validate MESSAGE's native replay, discarding unusable metadata.

MODEL is the target model, because a signature is not portable across models.
ON-DEGRADE receives the diagnostic text of metadata that had to be discarded and
never any message content or signature.  The answer is index-aligned metadata, or
NIL for foreign, cross-model, or degraded history."
  (handler-case (%validate-replay message model)
    (eikonal.harness.native.llm:llm-error (condition)
      (unless (equal (eikonal.harness.native.llm:harness.error.code condition) "INVALID_REPLAY_STATE")
        (error condition))
      (when on-degrade
        (funcall on-degrade (eikonal.harness.native.llm:harness.error.message condition)))
      nil)))
