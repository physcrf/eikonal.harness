;;;; summarizer.lisp --- default one-shot summarization and checkpoint framing
;;;;
;;;; Port of `compaction-basic/src/summarizer.ts'.  The default summarizer
;;;; replays the last routed request's prefix — the derived system head and the
;;;; shadowed region in surface order — through `ctx.llm.stream()' and appends the
;;;; compaction instruction as the FINAL user message, so the auxiliary call is a
;;;; genuine prefix of the conversation and reuses the provider's warm KV cache.
;;;; `frameSummary' wraps the safe text output in the durable checkpoint framing.
;;;;
;;;; Shapes:
;;;;
;;;;   one summarization input  ([:tools #(SCHEMA ...)] :messages #(MESSAGE ...))
;;;;   one summary result       (:summary #(BLOCK ...) :provider TEXT :model TEXT
;;;;                              [:max-tokens N] [:usage USAGE]
;;;;                              :raw-output #(BLOCK ...) :llm-stream-call T)
;;;;
;;;; Differences from the original:
;;;;
;;;;   The summarization call is synchronous
;;;;     `for await (const chunk of ctx.llm.stream(options))' is a loop over the
;;;;     vector EIKONAL.HARNESS.LLM.LLM's LLM-STREAM answers; there is no async iterable here.
;;;;   A summary result is a plist with named members
;;;;     `SummaryResult' is plain data, so a plist carries it.  The two variants of
;;;;     the original's intersection type are one shape here: `:llm-stream-call'
;;;;     is present only for a call through this context's LLM seam, and
;;;;     `:raw-output' accompanies it.
;;;;   `finishError' returns a condition, not a value to throw
;;;;     The original returns an `Error' the caller throws.  The same condition is
;;;;     built here and the caller signals it; a provider `error' or `aborted'
;;;;     finish becomes the typed LLM error through MAKE-LLM-ERROR, exactly as
;;;;     `new LlmError(...)' did.
;;;;   The max-token cap failure is this package's own condition
;;;;     `error.code = "MAX_TOKENS"' is SUMMARIZATION-TRUNCATED-ERROR with the
;;;;     keyword code `:MAX-TOKENS'.
;;;;   `.trim()' is a blank-string test
;;;;     `String.prototype.trim' removes every JavaScript whitespace character;
;;;;     %BLANK-TEXT-P tests the same common whitespace set.
;;;;   The message is built with CREATE-USER-MESSAGE's positional arguments
;;;;     `createUserMessage({ content, source })' is `(create-user-message content
;;;;     source)' here.

(in-package #:eikonal.harness.native.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; The durable checkpoint framing
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +summary-open-tag+ "<compacted-summary>"
  :test #'equalp
  :documentation "The tag opening the structured summary inside the landed checkpoint node.")

(alexandria:define-constant +summary-close-tag+ "</compacted-summary>"
  :test #'equalp
  :documentation "The tag closing the structured summary inside the landed checkpoint node.")

(alexandria:define-constant +checkpoint-preamble+ "This is an automatically generated checkpoint condensing an earlier span of the conversation to free up context. Treat the captured context as established background and build on it without restating it. Continue the task directly from the messages that follow, without acknowledging this checkpoint."
  :test #'equalp
  :documentation "Framing that makes the replacement user message established context.")

(defparameter +compaction-instruction+
  (format nil "~{~a~^~%~}"
          (list
           "You are now acting as a compaction engine for this AI coding assistant. Condense the conversation ABOVE into a structured checkpoint that lets another model resume the work with no loss of essential context."
           ""
           "Output EXACTLY the Markdown structure below: keep every section, in order. Use terse bullets, not prose paragraphs. Write \"(none)\" for an empty section — never drop a section."
           ""
           "## Primary Request and Intent"
           "- [the user's original and evolving goals; quote verbatim where the exact wording matters]"
           ""
           "## Key Technical Concepts"
           "- [technologies, frameworks, patterns, and conventions in play]"
           ""
           "## Files and Code"
           "- [exact path: why it matters, key changes or snippets]"
           ""
           "## Errors and Fixes"
           "- [error: how it was resolved, plus any related user feedback]"
           ""
           "## Pending Jobs"
           "- [explicitly requested work not yet completed]"
           ""
           "## Current Work"
           "- [precisely what was in progress at this checkpoint]"
           ""
           "## Next Step"
           "- [the single next action, directly in line with the most recent request, or \"(none)\"]"
           ""
           "## Critical Context"
           "- [decisions and their rationale, constraints, user preferences, open questions, data needed to continue]"
           ""
           "Rules:"
           "- Write concise English engineering prose. Preserve exact file paths, commands, error strings, identifiers, numeric values, function signatures, and syntax fragments."
           "- Capture user feedback and explicit instructions faithfully, especially corrections."
           "- Do NOT mention this summarization request or that the context was compacted."
           "- Output only the checkpoint text: do not call any tool or take any other action."
           (format nil
                   "- If the conversation already contains a ~a block, it is a PRIOR checkpoint. Do not copy it forward verbatim: preserve still-true facts, drop stale ones, and merge newer information into a single consolidated summary under the same structure."
                   +summary-open-tag+)))
  "The summarization directive, delivered as the FINAL user message.

Keeping the conversation's own system prompt, tools, and message prefix in front
of it makes the auxiliary call a genuine prefix of the last routed request, so the
provider's KV cache is reused instead of invalidated.")

(defun frame-summary (summary)
  "Wrap raw SUMMARY blocks in the durable checkpoint framing.

SUMMARY is the safe text-only model output; the answer is content for the
synthesized replacement user message."
  (concatenate 'vector
               (vector (list :type :text
                             :text (format nil "~a~%~%~a"
                                           +checkpoint-preamble+ +summary-open-tag+)))
               (coerce summary 'vector)
               (vector (list :type :text :text +summary-close-tag+))))

;;; ---------------------------------------------------------------------------
;;; Reading a finish and projecting the output
;;; ---------------------------------------------------------------------------

(defun %blank-text-p (text)
  "Whether TEXT is empty or only whitespace, the original's `text.trim().length === 0'."
  (zerop (length (string-trim '(#\Space #\Tab #\Newline #\Return #\Page) text))))

(defun finish-error (finish)
  "Map a terminal summarization FINISH to its fail-closed condition, or NIL.

An `error' or `aborted' finish becomes the typed LLM error carrying the failure's
own code; a `max-tokens' finish becomes SUMMARIZATION-TRUNCATED-ERROR; any other
finish is no error at all."
  (let ((kind (finish-reason-kind finish)))
    (cond
      ((or (eq kind :error) (eq kind :aborted))
       (let ((failure (finish-reason-failure finish)))
         (make-llm-error (llm-failure-message failure)
                         (llm-failure-code failure)
                         :cause failure)))
      ((eq kind :max-tokens)
       (make-condition 'summarization-truncated-error))
      (t nil))))

(defun summary-text (blocks)
  "Reject visual output and keep only text before synthesizing a user message.

BLOCKS is the raw assembled provider output.  Answers the text-only projection, or
signals the typed UNSUPPORTED_CONTENT LLM error when an image appears at any
tool-result depth."
  (when (content-has-image blocks)
    (error (make-llm-error "compaction summary cannot contain image output"
                           "UNSUPPORTED_CONTENT")))
  (coerce (remove-if-not (lambda (block) (eq (content-block-type block) :text))
                         (coerce blocks 'list))
          'vector))

;;; ---------------------------------------------------------------------------
;;; summarizeWithLlm
;;; ---------------------------------------------------------------------------

(defun summarize-with-llm (llm config input agent &optional signal)
  "Run the default cache-reusing summarization call.

LLM is the injected model runtime, CONFIG the resolved backend configuration,
INPUT the replayed conversation prefix to condense, AGENT the owner supplying the
routed history, fallback model, and session id, and SIGNAL the optional
cancellation forwarded to the adapter.  Answers safe text-only summary blocks
together with the exact call envelope and output.

The runtime's own context is what the context-taking stream seam resolves it
through, so the constructor argument takes the place of the plugin's `ctx.llm'."
  (let* ((latest (getf (session-request-header (agent-session agent)) :config))
         (configured (let ((provider (getf config :summarization-provider)))
                       (if (and (stringp provider) (plusp (length provider)))
                           (list :provider provider
                                 :model (getf config :summarization-model))
                           nil)))
         (agent-target (let ((provider (agent-options-provider (agent-options agent)))
                             (model (agent-options-model (agent-options agent))))
                         (if (and (stringp provider) (plusp (length provider))
                                  (stringp model) (plusp (length model)))
                             (list :provider provider :model model)
                             nil)))
         (target (or configured latest agent-target)))
    (unless target
      (error 'no-summarization-target-error))
    (let* ((messages (concatenate
                      'vector
                      (coerce (getf input :messages) 'vector)
                      (vector (create-user-message
                               (vector (list :type :text :text +compaction-instruction+))
                               (list :kind :compact-basic)))))
           (tools (getf input :tools))
           (options (append (list :provider (getf target :provider)
                                  :model (getf target :model)
                                  :messages messages)
                            (when tools (list :tools (subseq tools 0)))
                            (list :max-tokens (getf config :max-tokens)
                                  :session-id (session-id (agent-session agent))
                                  :purpose "compaction")
                            (when signal (list :signal signal))))
           (assembler (make-block-assembler)))
      (loop for chunk across (llm-stream (cordis:service-ctx llm) options)
            do (assembler-push assembler chunk))
      (let ((error (finish-error (assembler-finish assembler))))
        (when error (error error)))
      (let* ((raw-output (assembler-blocks assembler))
             (summary (summary-text raw-output)))
        (unless (some (lambda (block) (not (%blank-text-p (getf block :text)))) summary)
          (error 'summarization-empty-error))
        (append (list :summary summary
                      :raw-output raw-output
                      :llm-stream-call t
                      :provider (getf options :provider)
                      :model (getf options :model)
                      :max-tokens (getf config :max-tokens))
                (let ((usage (assembler-usage assembler)))
                  (when usage (list :usage usage))))))))
