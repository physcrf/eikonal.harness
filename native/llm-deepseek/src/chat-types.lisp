;;;; chat-types.lisp --- the chat-completions wire vocabulary
;;;;
;;;; Port of `protocols/chat-completions/types.ts`.  Upstream the file is types
;;;; only, so what survives is the vocabulary: the request shapes are written out
;;;; in CHAT-SERIALIZE.LISP, where they are built, and the response shapes are
;;;; read through the accessors below, which is what a reader uses in place of the
;;;; original's property reads.
;;;;
;;;;   chunk   ("choices" #(CHOICE…) ["usage" USAGE])
;;;;   choice  (["delta" DELTA] ["finish_reason" "stop"])
;;;;   delta   (["role" "assistant"] ["content" "…"] ["reasoning_content" "…"]
;;;;             ["tool_calls" #(CALL…)])
;;;;   call    ("index" 0 ["id" "…"] ["type" "function"]
;;;;             ["function" ("name" "…" "arguments" "…")])
;;;;   usage   ("prompt_tokens" 10 "completion_tokens" 5 ["total_tokens" 15]
;;;;             ["prompt_cache_hit_tokens" 2] ["prompt_cache_miss_tokens" 8]
;;;;             ["prompt_tokens_details" ("cached_tokens" 2)]
;;;;             ["completion_tokens_details" ("reasoning_tokens" 4)])
;;;;
;;;; Every one of these is a wire object, so its keys are strings and it is read
;;;; through EIKONAL.HARNESS.UTIL.JSON.  A field the provider filled with a scalar rather than
;;;; the shape the type claims reads as absent, which is what the original's
;;;; optional chaining does and what the translator's tolerance for a remote
;;;; encoder depends on.
;;;;
;;;; `stream_options` is sent but never read back, and `stop`, `temperature`, and
;;;; `max_tokens` are plain request fields with no reader; the request shapes
;;;; themselves are documented where they are built.

(in-package #:eikonal.harness.native.llm-deepseek)

(alexandria:define-constant +done+ "[DONE]"
  :test #'equalp
  :documentation "The terminal payload DeepSeek and OpenAI send after the last chunk.

It is a constant: the EQUALP test replaces the equal string on reload without the
EQL mismatch DEFCONSTANT would signal.")

;;; ---------------------------------------------------------------------------
;;; One streamed chunk
;;; ---------------------------------------------------------------------------

(defun wire-chunk-choices (chunk)
  "The streamed choices CHUNK carries, or NIL.

A request always asks for one choice, but the field is an array and the
translator iterates it."
  (%wire-field chunk "choices"))

(defun wire-chunk-usage (chunk)
  "The accounting CHUNK carries, or NIL.

It arrives attached to the finish chunk or as a trailing usage-only chunk, which
is why the translator keeps the latest rather than the first."
  (%wire-field chunk "usage"))

(defun wire-choice-delta (choice)
  "The incremental content CHOICE carries, or NIL."
  (%wire-field choice "delta"))

(defun wire-choice-finish-reason (choice)
  "The terminal reason CHOICE carries, or NIL.

It is non-null only on the choice's terminal chunk."
  (%wire-field choice "finish_reason"))

(defun wire-delta-content (delta)
  "The visible text DELTA carries, or NIL.

Null and an empty string both mean this delta carries none, and neither opens a
text block."
  (%wire-field delta "content"))

(defun wire-delta-reasoning-content (delta)
  "The thinking-mode text DELTA carries, or NIL.

The first chunk of a thinking stream carries an empty string, which must not open
a reasoning block; the field is absent entirely outside thinking mode."
  (%wire-field delta "reasoning_content"))

(defun wire-delta-tool-calls (delta)
  "The tool-call fragments DELTA carries, or NIL."
  (%wire-field delta "tool_calls"))

;;; ---------------------------------------------------------------------------
;;; One tool-call fragment
;;; ---------------------------------------------------------------------------

(defun wire-tool-call-index (call)
  "The call CALL belongs to.

Fragments sharing an index concatenate into one call, which is what disambiguates
parallel calls."
  (%wire-field call "index"))

(defun wire-tool-call-id (call)
  "The provider-issued identity CALL carries, or NIL.

It is carried by the first fragment of a call, and a continuation fragment that
repeats it empty means unchanged."
  (%wire-field call "id"))

(defun wire-tool-call-function (call)
  "The function object CALL carries, or NIL."
  (%wire-field call "function"))

(defun wire-tool-call-name (call)
  "The tool name CALL carries, or NIL."
  (%wire-field (wire-tool-call-function call) "name"))

(defun wire-tool-call-arguments (call)
  "The argument JSON fragment CALL carries, or NIL."
  (%wire-field (wire-tool-call-function call) "arguments"))

;;; ---------------------------------------------------------------------------
;;; Accounting
;;; ---------------------------------------------------------------------------

(defun wire-usage-prompt-tokens (usage)
  "The prompt token count USAGE reports.

It INCLUDES cache hits, which is why the translator subtracts them out."
  (%wire-field usage "prompt_tokens"))

(defun wire-usage-completion-tokens (usage)
  "The completion token count USAGE reports."
  (%wire-field usage "completion_tokens"))

(defun wire-usage-total-tokens (usage)
  "The aggregate USAGE reports, or NIL."
  (%wire-field usage "total_tokens"))

(defun wire-usage-prompt-cache-hit-tokens (usage)
  "The cache-hit count USAGE reports in DeepSeek's own spelling, or NIL."
  (%wire-field usage "prompt_cache_hit_tokens"))

(defun wire-usage-cached-tokens (usage)
  "The cache-hit count USAGE reports in the OpenAI-compatible spelling, or NIL."
  (%wire-field (%wire-field usage "prompt_tokens_details") "cached_tokens"))

(defun wire-usage-reasoning-tokens (usage)
  "The reasoning token count USAGE reports, or NIL."
  (%wire-field (%wire-field usage "completion_tokens_details") "reasoning_tokens"))

;;; ---------------------------------------------------------------------------
;;; The error body
;;; ---------------------------------------------------------------------------

(defun wire-error-error (body)
  "The error object a non-success BODY carries, or NIL."
  (%wire-field body "error"))

(defun wire-error-message (error)
  "The provider's message text in one ERROR object, or NIL."
  (%wire-field error "message"))

(defun wire-error-code (error)
  "The provider's code in one ERROR object, or NIL."
  (%wire-field error "code"))

(defun wire-error-type (error)
  "The provider's type in one ERROR object, or NIL."
  (%wire-field error "type"))
