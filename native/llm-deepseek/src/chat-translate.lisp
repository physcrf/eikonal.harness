;;;; chat-translate.lisp --- DeepSeek SSE payloads into the harness stream
;;;;
;;;; Port of `protocols/chat-completions/translate.ts`.  One stateful harness
;;;; block per content, reasoning, or tool-call index; an empty initial reasoning
;;;; delta does not open a block; and the finish reason and the latest usage are
;;;; deferred until `[DONE]`, which covers both the finish-attached and the
;;;; trailing usage-only shapes while ensuring no chunk follows `finish`.
;;;;
;;;;   block  (:index 0 :kind :text | :reasoning | :tool-call :text "…"
;;;;            [:call-id "…"] [:name "…"])
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The payloads are a vector, not an iterator
;;;;     `translate` is an async generator upstream and a function of one payload
;;;;     vector here, because there is no asynchrony: the whole response body is
;;;;     already in hand by the time framing runs.  It answers the whole chunk
;;;;     vector, which is the shape EIKONAL.HARNESS.LLM.LLM's `stream` already has.
;;;;
;;;;   A usage object without counts is malformed
;;;;     `prompt_tokens` and `completion_tokens` are required by the wire type,
;;;;     and the original reads them unguarded: a provider that omitted one would
;;;;     make the count NaN, which has no JSON spelling and would fail the durable
;;;;     record it lands in.  A missing or non-integer count is therefore
;;;;     MALFORMED_RESPONSE here, which ends the stream with a diagnosable code.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun map-finish-reason (reason)
  "Map the wire finish reason vocabulary to the harness finish reason.

An unrecognized value — `content_filter`, `insufficient_system_resource`, a
future addition — becomes an :ERROR finish whose code is the value uppercased."
  (cond ((equal reason "stop") (list :kind :stop))
        ((equal reason "tool_calls") (list :kind :tool-calls))
        ((equal reason "length") (list :kind :max-tokens))
        (t (list :kind :error
                 :failure (list :message (format nil "model stopped: ~a" reason)
                                :code (string-upcase reason))))))

(defun %usage-count (usage field reader)
  "The non-negative integer USAGE states for FIELD, or a refusal.

See the file header for why a missing count is a failure rather than a NaN."
  (let ((value (funcall reader usage)))
    (unless (and (integerp value) (<= 0 value))
      (error (eikonal.harness.native.llm:make-llm-error
              (format nil "DeepSeek stream: invalid ~a" field)
              "MALFORMED_RESPONSE")))
    value))

(defun map-usage (usage)
  "Map wire usage fields into disjoint harness counts.

DeepSeek's `prompt_tokens` INCLUDES cache hits, so cache reads are subtracted out
of :INPUT-TOKENS.  An exact total is present only when the aggregate counters are
valid and agree with any total the provider stated."
  (let* ((cached (%wire-nullish (wire-usage-cached-tokens usage)))
         (cache-read (if (null cached) (wire-usage-prompt-cache-hit-tokens usage) cached))
         (reasoning (wire-usage-reasoning-tokens usage))
         (prompt (%usage-count usage "prompt_tokens" #'wire-usage-prompt-tokens))
         (completion (%usage-count usage "completion_tokens" #'wire-usage-completion-tokens))
         (stated-total (wire-usage-total-tokens usage))
         (combined (+ prompt completion))
         (exact-total (and (<= combined +max-safe-integer+)
                           (or (null stated-total) (eql stated-total combined)))))
    (append (list :input-tokens (- prompt (or cache-read 0))
                  :output-tokens completion)
            (when exact-total (list :total-tokens combined))
            ;; A zero count is stated rather than absent, which is what the
            ;; original's `!== undefined` distinguishes and `when` alone would
            ;; not: zero is a true value in CL, but the reader's NIL is what
            ;; stands for absence here.
            (unless (null cache-read) (list :cache-read-tokens cache-read))
            (unless (null reasoning) (list :reasoning-tokens reasoning)))))

(defun %accept-identity (current incoming)
  "The tool-call identity in force after one delta.

`id` and `name` are identity rather than accumulation: the wire sends each once,
on the call's first delta, and a continuation delta that re-sends the field
empty — or null, which some OpenAI-compatible gateways fill in — means no update
rather than a clear.  The wire type is a claim about a remote encoder, so
anything but a non-empty string leaves the established value alone."
  (if (and (stringp incoming) (plusp (length incoming))) incoming current))

(defun %close-block (block)
  "The final content block one open BLOCK becomes."
  (case (getf block :kind)
    (:text (list :type :text :text (getf block :text)))
    (:reasoning (list :type :reasoning :text (getf block :text)))
    (:tool-call (list :type :tool-call
                      :id (or (getf block :call-id) "")
                      :name (or (getf block :name) "")
                      :arguments (getf block :text)))))

(defstruct (chat-translator (:constructor make-chat-translator))
  "The state one chat-completions translation keeps between payloads.

The walk below is the original's, one payload at a time: the blocks it has opened
and their order, what the finish reason and usage will be once the sentinel
arrives, and the next block index to hand out.  Keeping that state here is what
lets a streamed response be translated as it arrives instead of after it ends."
  (next-index 0)
  (text-block nil)
  (reasoning-block nil)
  (tool-blocks (make-hash-table :test #'eql))
  (order '())
  (pending-finish nil)
  (pending-usage nil)
  (finished nil))

(defun chat-translator-step (translator payload)
  "Consume one SSE data PAYLOAD, answering the chunks it produced, in order.

The `[DONE]` sentinel answers every terminal chunk — the block ends, usage, and
the finish — and marks TRANSLATOR finished.  Nothing after a sentinel produces
anything, which is the original's own early exit, and a malformed payload is
MALFORMED_RESPONSE.

The body is the original walk with its local state moved into TRANSLATOR, so the
two cannot drift: the SYMBOL-MACROLET below is what makes the same sentences read
the same way."
  (symbol-macrolet ((next-index (chat-translator-next-index translator))
                    (text-block (chat-translator-text-block translator))
                    (reasoning-block (chat-translator-reasoning-block translator))
                    (tool-blocks (chat-translator-tool-blocks translator))
                    (order (chat-translator-order translator))
                    (pending-finish (chat-translator-pending-finish translator))
                    (pending-usage (chat-translator-pending-usage translator)))
    (unless (chat-translator-finished translator)
      (let ((chunks '()))
        (labels ((emit (chunk) (push chunk chunks))
                 (open-block (kind)
                   (let ((block (list :index next-index :kind kind :text ""
                                      :call-id nil :name nil)))
                     (incf next-index)
                     (push block order)
                     block)))
          (if (equal payload +done+)
              (progn
                (dolist (block (nreverse order))
                  (emit (list :type :block-end
                              :index (getf block :index)
                              :block (%close-block block))))
                (when pending-usage
                  (emit (list :type :usage :usage pending-usage)))
                (let ((reason (or pending-finish (list :kind :stop))))
                  (emit (list :type :finish
                              :reason (if (and (eq (getf reason :kind) :stop)
                                               (null order))
                                          (list :kind :error
                                                :failure (list :message "model returned a completed response with no content"
                                                               :code eikonal.harness.native.llm:+empty-response-code+))
                                          reason))))
                (setf (chat-translator-finished translator) t))
              (let ((chunk (handler-case (eikonal.harness.util.json:json-parse payload)
                             (error ()
                               (error (eikonal.harness.native.llm:make-llm-error
                                       (format nil "malformed SSE payload: ~a"
                                               (subseq payload 0 (min 120 (length payload))))
                                       "MALFORMED_RESPONSE"))))))
                (loop for choice across (or (%wire-nullish (wire-chunk-choices chunk)) #())
                      do (let ((delta (wire-choice-delta choice)))
                           ;; Reasoning first: thinking mode interleaves it before
                           ;; text, and the empty-string first chunk must not open
                           ;; a block.
                           (let ((reasoning (wire-delta-reasoning-content delta)))
                             (when (and (stringp reasoning) (plusp (length reasoning)))
                               (unless reasoning-block
                                 (setf reasoning-block (open-block :reasoning))
                                 (emit (list :type :block-start
                                             :index (getf reasoning-block :index)
                                             :block-type :reasoning)))
                               (setf (getf reasoning-block :text)
                                     (concatenate 'string (getf reasoning-block :text) reasoning))
                               (emit (list :type :reasoning-delta
                                           :index (getf reasoning-block :index)
                                           :text reasoning))))
                           (let ((content (wire-delta-content delta)))
                             (when (and (stringp content) (plusp (length content)))
                               (unless text-block
                                 (setf text-block (open-block :text))
                                 (emit (list :type :block-start
                                             :index (getf text-block :index)
                                             :block-type :text)))
                               (setf (getf text-block :text)
                                     (concatenate 'string (getf text-block :text) content))
                               (emit (list :type :text-delta
                                           :index (getf text-block :index)
                                           :text content))))
                           (loop for call across (or (%wire-nullish (wire-delta-tool-calls delta)) #())
                                 do (let* ((wire-index (wire-tool-call-index call))
                                           (block (gethash wire-index tool-blocks)))
                                      (unless block
                                        (setf block (open-block :tool-call))
                                        (setf (gethash wire-index tool-blocks) block)
                                        (emit (list :type :block-start
                                                    :index (getf block :index)
                                                    :block-type :tool-call)))
                                      (setf (getf block :call-id)
                                            (%accept-identity (getf block :call-id)
                                                              (wire-tool-call-id call)))
                                      (setf (getf block :name)
                                            (%accept-identity (getf block :name)
                                                              (wire-tool-call-name call)))
                                      (let ((fragment (or (%wire-nullish (wire-tool-call-arguments call)) "")))
                                        (setf (getf block :text)
                                              (concatenate 'string (getf block :text) fragment))
                                        (emit (append (list :type :tool-call-delta
                                                            :index (getf block :index)
                                                            :id (or (getf block :call-id) ""))
                                                      (when (getf block :name)
                                                        (list :name (getf block :name)))
                                                      (list :arguments-delta fragment))))))
                           (let ((finish (wire-choice-finish-reason choice)))
                             (when (stringp finish)
                               (setf pending-finish (map-finish-reason finish))))))
                ;; Usage may arrive attached to the finish chunk or as a trailing
                ;; usage-only chunk, so the latest wins.
                (when (wire-chunk-usage chunk)
                  (setf pending-usage (map-usage (wire-chunk-usage chunk))))))
          (nreverse chunks))))))

(defun chat-translate (payloads)
  "Consume SSE data payloads ending with `[DONE]` and answer the chunk vector.

A malformed JSON payload ends the stream with MALFORMED_RESPONSE.  Block ends,
usage, and the finish reason are all deferred to the sentinel, and a stop or
absent finish with no opened block is a degenerate provider completion, which maps
to an EMPTY_RESPONSE error finish rather than a successful empty message.

This is CHAT-TRANSLATOR-STEP run over a whole payload vector, which is what a
transport that answers at once hands over; a streamed response steps the same
translator per frame instead, so the two cannot disagree."
  (let ((translator (make-chat-translator))
        (chunks '()))
    (loop for payload across payloads
          do (dolist (chunk (chat-translator-step translator payload))
               (push chunk chunks))
             ;; The original stops at the sentinel, so a payload after it is never
             ;; parsed; so does this.
             (when (chat-translator-finished translator)
               (return)))
    (unless (chat-translator-finished translator)
      ;; `%chat-sse-payloads` guarantees the sentinel or signals, so reaching here
      ;; means the payload source violated that contract.
      (error (eikonal.harness.native.llm:make-llm-error "SSE payload stream ended without [DONE]"
                                         "STREAM_CLOSED")))
    (coerce (nreverse chunks) 'vector)))
