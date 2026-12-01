;;;; messages-translate.lisp --- Messages events into the harness stream
;;;;
;;;; Port of `protocols/messages/translate.ts`.  The Messages protocol streams
;;;; named events rather than OpenAI-style deltas: a block is announced, filled by
;;;; deltas, and closed, and the stop reason and the final accounting arrive after
;;;; every block has settled.  Block order is the provider's, and usage is
;;;; cumulative, so the last value each event carries is the one that stands.
;;;;
;;;;   block  (:index 0 :content CONTENT :replay REPLAY-BLOCK :closed NIL
;;;;            :json "")
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The events are a vector, not an iterator
;;;;     `translate` is an async generator upstream and a function of one event
;;;;     vector here; the whole response body is already in hand when framing
;;;;     runs.  It answers the whole chunk vector.
;;;;
;;;;   A tool input is rendered through EIKONAL.HARNESS.UTIL.JSON
;;;;     `JSON.stringify(object(native.input))` becomes that package's writer over
;;;;     the same value, so an empty input renders as `{}` rather than as `null`
;;;;     and a `false` inside the input stays `false`.
;;;;
;;;;   The `string` helper is local
;;;;     The original exports it and no other module imports it, so it is
;;;;     %STRING-FIELD here rather than an export that nothing reads.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun %string-field (value)
  "VALUE as a required string field."
  (unless (stringp value)
    (error (eikonal.harness.native.llm:make-llm-error
            "DeepSeek Messages expected a string field" "MALFORMED_RESPONSE")))
  value)

(defun %messages-malformed (detail)
  "The MALFORMED_RESPONSE failure one stream detail is reported as."
  (error (eikonal.harness.native.llm:make-llm-error
          (format nil "DeepSeek Messages stream: ~a" detail)
          "MALFORMED_RESPONSE")))

(defun %event-index (event)
  "The block index EVENT addresses, or a refusal."
  (let ((index (%wire-field event "index")))
    (unless (and (integerp index) (<= 0 index +max-safe-integer+))
      (%messages-malformed "invalid block index"))
    index))

(defun %update-usage (usage raw)
  "Fold one usage object RAW into the cumulative USAGE.

The four counters are disjoint and cumulative, so an event that states one
replaces it rather than adding to it."
  (let ((fields (messages-object raw)))
    (dolist (pair '(("input_tokens" . :input-tokens)
                    ("output_tokens" . :output-tokens)
                    ("cache_read_input_tokens" . :cache-read-tokens)
                    ("cache_creation_input_tokens" . :cache-write-tokens)))
      (let ((value (%wire-field fields (car pair))))
        (when value
          (unless (and (integerp value) (<= 0 value))
            (%messages-malformed (format nil "invalid ~a" (car pair))))
          (setf (getf usage (cdr pair)) value))))))

(defun %start-block (event index)
  "The open block one `content_block_start` EVENT announces.

INDEX is the harness block index, which is the count of blocks opened so far
rather than the provider's own index; the two differ when a provider skips one."
  (let* ((native (messages-object (%wire-field event "content_block")))
         (type (%wire-field native "type")))
    (cond ((equal type "text")
           (list :index index
                 :content (list :type :text :text (%string-field (%wire-field native "text")))
                 :replay (list :type :text)
                 :closed nil
                 :json ""))
          ((equal type "thinking")
           (let ((signature (%wire-field native "signature")))
             (list :index index
                   :content (list :type :reasoning
                                  :text (%string-field (%wire-field native "thinking")))
                   :replay (list :type :reasoning
                                 :signature (and signature (%string-field signature)))
                   :closed nil
                   :json "")))
          ((equal type "tool_use")
           (let* ((id (%string-field (%wire-field native "id")))
                  (name (%string-field (%wire-field native "name")))
                  (input (messages-object (%wire-field native "input"))))
             (when (or (zerop (length id)) (zerop (length name)))
               (%messages-malformed "empty tool identity"))
             (list :index index
                   :content (list :type :tool-call :id id :name name
                                  :arguments (eikonal.harness.util.json:json-stringify input))
                   :replay (list :type :tool-call)
                   :closed nil
                   :json "")))
          (t (error (eikonal.harness.native.llm:make-llm-error
                     (format nil "DeepSeek Messages does not support response block ~a"
                             type)
                     "UNSUPPORTED_CONTENT"))))))

(defun %delta-chunk (block raw)
  "The chunk one `content_block_delta` RAW contributes, or NIL.

A signature delta accumulates into the block's replay metadata and yields no
chunk, because a signature is not model-visible content."
  (let ((delta (messages-object raw))
        (content (getf block :content))
        (index (getf block :index)))
    (let ((type (%wire-field delta "type"))
          (content-type (getf content :type)))
      (cond ((and (equal type "text_delta") (eq content-type :text))
             (let ((text (%string-field (%wire-field delta "text"))))
               (setf (getf content :text) (concatenate 'string (getf content :text) text))
               (list :type :text-delta :index index :text text)))
            ((and (equal type "thinking_delta") (eq content-type :reasoning))
             (let ((text (%string-field (%wire-field delta "thinking"))))
               (setf (getf content :text) (concatenate 'string (getf content :text) text))
               (list :type :reasoning-delta :index index :text text)))
            ((and (equal type "signature_delta") (eq content-type :reasoning))
             (let* ((replay (getf block :replay))
                    (signature (%string-field (%wire-field delta "signature"))))
               (setf (getf replay :signature)
                     (concatenate 'string (or (getf replay :signature) "") signature))
               nil))
            ((and (equal type "input_json_delta") (eq content-type :tool-call))
             (let ((fragment (%string-field (%wire-field delta "partial_json"))))
               (setf (getf block :json) (concatenate 'string (getf block :json) fragment))
               (list :type :tool-call-delta :index index
                     :id (getf content :id) :arguments-delta fragment)))
            (t (%messages-malformed
                (format nil "unsupported delta ~a for ~(~a~)" type content-type)))))))

(defun %stop-reason (raw)
  "The harness finish reason one wire stop reason RAW names."
  (cond ((or (equal raw "end_turn") (equal raw "stop_sequence")) (list :kind :stop))
        ((equal raw "tool_use") (list :kind :tool-calls))
        ((equal raw "max_tokens") (list :kind :max-tokens))
        (t (%messages-malformed (format nil "unsupported stop reason ~a" raw)))))

(defstruct (messages-translator (:constructor make-messages-translator (model)))
  "The state one Messages translation keeps between decoded events.

The walk below is the original's, one event at a time: the blocks it has opened by
wire index and their order, the usage accumulator, the settlement reason, and
whether `message_start` has been seen.  MODEL is the requested model id, which
the durable replay state on the terminal chunks records.  Keeping that state here
is what lets a streamed response be translated as it arrives."
  (model nil :read-only t)
  (blocks (make-hash-table :test #'eql))
  (order '())
  (usage (list :input-tokens 0 :output-tokens 0 :total-tokens nil
               :cache-read-tokens nil :cache-write-tokens nil))
  (started nil)
  (reason nil)
  (finished nil))

(defun messages-translator-step (translator event)
  "Consume one decoded provider EVENT, answering the chunks it produced, in order.

`message_stop` answers the terminal usage and finish chunks and marks TRANSLATOR
finished; nothing after it produces anything, which is the original's own exit.
The validations are the original's: a duplicate start, a delta or stop without an
open block, an unsupported stop reason, and tool input that is not a JSON object
are all MALFORMED_RESPONSE, and a stop with no content is EMPTY_RESPONSE.

The body is the original walk with its local state moved into TRANSLATOR, so the
two cannot drift: the SYMBOL-MACROLET below is what makes the same sentences read
the same way."
  (symbol-macrolet ((blocks (messages-translator-blocks translator))
                    (order (messages-translator-order translator))
                    (usage (messages-translator-usage translator))
                    (started (messages-translator-started translator))
                    (reason (messages-translator-reason translator))
                    (model (messages-translator-model translator)))
    (unless (messages-translator-finished translator)
      (let ((chunks '()))
        (labels ((emit (chunk) (push chunk chunks)))
          (let ((type (%wire-field event "type")))
            (cond ((equal type "message_start")
                   (when started (%messages-malformed "duplicate message_start"))
                   (%update-usage usage
                                  (%wire-field (messages-object (%wire-field event "message"))
                                               "usage"))
                   (setf started t))
                  ((not (member type '("content_block_start" "content_block_delta"
                                       "content_block_stop" "message_delta"
                                       "message_stop")
                               :test #'equal))
                   ;; Anthropic permits additional event types, and
                   ;; content-bearing events are validated below.
                   nil)
                  ((not started) (%messages-malformed "event precedes message_start"))
                  ((equal type "content_block_start")
                   (let ((wire-index (%event-index event)))
                     (when (or (gethash wire-index blocks) reason)
                       (%messages-malformed
                        "block starts after settlement or repeats an index"))
                     (let ((block (%start-block event (length order))))
                       (setf (gethash wire-index blocks) block)
                       (push block order)
                       (emit (list :type :block-start
                                   :index (getf block :index)
                                   :block-type (getf (getf block :content) :type)))
                       (let ((content (getf block :content)))
                         (if (member (getf content :type) '(:text :reasoning))
                             (when (plusp (length (getf content :text)))
                               (emit (list :type (if (eq (getf content :type) :text)
                                                     :text-delta
                                                     :reasoning-delta)
                                           :index (getf block :index)
                                           :text (getf content :text))))
                             (emit (list :type :tool-call-delta
                                         :index (getf block :index)
                                         :id (getf content :id)
                                         :name (getf content :name)
                                         :arguments-delta "")))))))
                  ((or (equal type "content_block_delta") (equal type "content_block_stop"))
                   (let ((block (gethash (%event-index event) blocks)))
                     (when (or (null block) (getf block :closed))
                       (%messages-malformed "delta/stop without an open block"))
                     (if (equal type "content_block_delta")
                         (let ((chunk (%delta-chunk block (%wire-field event "delta"))))
                           (when chunk (emit chunk)))
                         (progn
                           (setf (getf block :closed) t)
                           (let ((content (getf block :content)))
                             (when (and (eq (getf content :type) :tool-call)
                                        (plusp (length (getf block :json))))
                               (setf (getf content :arguments) (getf block :json))))
                           (emit (list :type :block-end
                                       :index (getf block :index)
                                       :block (copy-list (getf block :content))))))))
                  ((equal type "message_delta")
                   (let ((delta (messages-object (%wire-field event "delta"))))
                     (let ((stop (%wire-field delta "stop_reason")))
                       ;; The original's `!= null' excludes null and absence alike;
                       ;; JSON null is the symbol NULL here, which a value read
                       ;; would treat as present.
                       (when (and stop
                                  (not (eikonal.harness.util.json:json-null-p stop)))
                         (setf reason (%stop-reason stop))))
                     (let ((event-usage (%wire-field event "usage")))
                       (when event-usage (%update-usage usage event-usage)))))
                  (t ;; message_stop
                   (when (or (null reason)
                             (some (lambda (block) (not (getf block :closed))) order))
                     (%messages-malformed
                      "message_stop without settled blocks and stop reason"))
                   (when (and (null order) (eq (getf reason :kind) :stop))
                     (error (eikonal.harness.native.llm:make-llm-error
                             "DeepSeek Messages returned no content" "EMPTY_RESPONSE")))
                   ;; Truncated tool JSON is retained in the stream and pruned by
                   ;; the shared assembler.
                   (unless (eq (getf reason :kind) :max-tokens)
                     (dolist (block order)
                       (let ((content (getf block :content)))
                         (when (eq (getf content :type) :tool-call)
                           (let ((parsed (handler-case
                                             (eikonal.harness.util.json:json-parse
                                              (getf content :arguments))
                                           (error () nil))))
                             (unless (eikonal.harness.util.json:json-object-p parsed)
                               (%messages-malformed "tool input is invalid JSON")))))))
                   (setf (getf usage :total-tokens)
                         (+ (getf usage :input-tokens)
                            (getf usage :output-tokens)
                            (or (getf usage :cache-read-tokens) 0)
                            (or (getf usage :cache-write-tokens) 0)))
                   (emit (list :type :usage :usage usage))
                   (emit (list :type :finish :reason reason
                               :replay-state
                               (messages-replay-state
                                model
                                (coerce (mapcar (lambda (block) (getf block :replay))
                                                (nreverse order))
                                        'vector))))
                   (setf (messages-translator-finished translator) t))))
          (nreverse chunks))))))

(defun messages-translate (events model)
  "Translate decoded provider EVENTS into the harness stream protocol.

MODEL is the requested model id, which the durable replay state records so a
later turn can tell whether its signature is still portable.  The answer is the
whole chunk vector: blocks, one final usage value, and exactly one terminal
finish.

This is MESSAGES-TRANSLATOR-STEP run over a whole event vector, which is what a
transport that answers at once hands over; a streamed response steps the same
translator per frame instead, so the two cannot disagree."
  (let ((translator (make-messages-translator model))
        (chunks '()))
    (loop for event across events
          do (dolist (chunk (messages-translator-step translator event))
               (push chunk chunks))
             ;; The original stops at message_stop, so an event after it is never
             ;; read; so does this.
             (when (messages-translator-finished translator)
               (return)))
    (unless (messages-translator-finished translator)
      (error (eikonal.harness.native.llm:make-llm-error
              "DeepSeek Messages stream ended before message_stop" "STREAM_CLOSED")))
    (coerce (nreverse chunks) 'vector)))
