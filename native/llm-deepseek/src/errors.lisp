;;;; errors.lisp --- the refusals this module authors itself.
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; packages/llm/llm-deepseek/src.  The original throws an undifferentiated
;;;; `Error' at every one of them, so the only thing a caller can match is the
;;;; wording.  Each refusal therefore gets a condition class here, the collection
;;;; CORDIS already performed for property access and CORE/SESSION,
;;;; CORE/AGENT-LOOP, and CORE/SYSTEM-PROMPT for their own modules, and the
;;;; reports reproduce that wording exactly: the text is what a surface renders,
;;;; what the plugin logs when it keeps the last good configuration, and what
;;;; every test in this module matches with `search'.
;;;;
;;;; Two families this file does not touch.  DEEPSEEK-FILES-ERROR and
;;;; FILE-RESOLUTION-FAILURE predate this collection and answer different
;;;; questions — a provider status to recover from, and whether a request may
;;;; fall back to inline images — so they keep their own roots.  What is here is
;;;; the class of refusal that had no type at all.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  LLM-DEEPSEEK-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE and
;;;;     AGENT-LOOP-ERROR-CODE already set; no caller parses a report.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     Most refusals name a value the caller needs — the model id, the option
;;;;     name, the dimensions — so that value is a slot and the report is computed
;;;;     from it, which is SESSION-PERSISTENCE's reading: one place a message can
;;;;     be wrong instead of two.  A refusal whose wording is fixed states the text
;;;;     in the report and takes no slots.
;;;;
;;;;   One class per rule, not per option
;;;;     Eight options are refused by the same sentence with only the option's own
;;;;     name changed.  They are one admission — `?maxRequestFilesBytes' and
;;;;     `?imageOffloadByteQuantum' fail the same way — so they are one class with
;;;;     the name as a slot, which is CORE/SESSION's reading of its two count
;;;;     refusals.  The three "must not exceed" cap checks and the two bounded
;;;;     integer ranges are read the same way.  Where the sentence itself differs,
;;;;     the classes stay apart: a `positive integer' is not a `positive safe
;;;;     integer', and a catalog entry's diagnostic names its model.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition llm-deepseek-error (error)
  ((code :initarg :code :reader llm-deepseek-error-code))
  (:documentation
   "Base for every refusal this module authors itself.

CODE is the stable machine-readable tag — `:unsupported-protocol',
`:catalog-model-duplicate' — and is what a caller routes on.  Every subclass
reports the wording the original threw, so a surface that renders this family
renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (llm-deepseek-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The model catalog
;;; ---------------------------------------------------------------------------

(define-condition catalog-image-detail-unsupported-error (llm-deepseek-error)
  ()
  (:default-initargs :code :catalog-image-detail-unsupported)
  (:documentation
   "A catalog entry still states the removed `imageDetail' field.

The refusal names no model because the field itself is what has to go, and the
replacement names what to write instead.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: catalog model imageDetail is no longer supported; use imagePixelBudget"
                           stream))))

(define-condition catalog-model-id-empty-error (llm-deepseek-error)
  ()
  (:default-initargs :code :catalog-model-id-empty)
  (:documentation
   "A catalog entry has no id, or an empty one.

The refusal cannot name the entry, because the id is the name it would use.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: catalog model ids must be non-empty" stream))))

(define-condition catalog-model-name-empty-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-name-empty-error-id))
  (:default-initargs :code :catalog-model-name-empty)
  (:documentation
   "A catalog entry states a name and states it empty.

An omitted name is legal — the entry then has no display name at all — so only a
stated-but-empty one is refused.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s has an empty name"
                     (catalog-model-name-empty-error-id condition)))))

(define-condition catalog-model-positive-integer-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-positive-integer-error-id)
   (field :initarg :field :reader catalog-model-positive-integer-error-field))
  (:default-initargs :code :catalog-model-positive-integer)
  (:documentation
   "A catalog entry's context window or token cap is not a positive integer.

One class for both fields because the sentence is one sentence with the field's
own name in it: `contextWindow' and `maxTokens' are refused the same way, and
FIELD is which one.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s ~a must be a positive integer"
                     (catalog-model-positive-integer-error-id condition)
                     (catalog-model-positive-integer-error-field condition)))))

(define-condition catalog-model-modalities-empty-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-modalities-empty-error-id))
  (:default-initargs :code :catalog-model-modalities-empty)
  (:documentation
   "A catalog entry declares no input modality at all.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s inputModalities must not be empty"
                     (catalog-model-modalities-empty-error-id condition)))))

(define-condition catalog-model-modality-unknown-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-modality-unknown-error-id))
  (:default-initargs :code :catalog-model-modality-unknown)
  (:documentation
   "A catalog entry declares a modality that is neither text nor image.

The widening to `:IMAGE' is what lets an entry state request-image limits, so an
unknown tag is refused rather than ignored.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s inputModalities must contain only \"text\" and \"image\""
                     (catalog-model-modality-unknown-error-id condition)))))

(define-condition catalog-model-modality-duplicate-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-modality-duplicate-error-id))
  (:default-initargs :code :catalog-model-modality-duplicate)
  (:documentation
   "A catalog entry declares one modality twice.

A duplicate changes nothing about the answer, which is why it is refused here
rather than silently removed: the entry says something its author did not mean.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s inputModalities must not contain duplicates"
                     (catalog-model-modality-duplicate-error-id condition)))))

(define-condition catalog-model-text-only-image-limits-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-text-only-image-limits-error-id))
  (:default-initargs :code :catalog-model-text-only-image-limits)
  (:documentation
   "A text-only catalog entry states a request-image budget or byte cap.

Either field would describe a route that cannot carry an image.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: text-only catalog model ~s cannot declare image request limits"
                     (catalog-model-text-only-image-limits-error-id condition)))))

(define-condition catalog-model-image-pixel-budget-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-image-pixel-budget-error-id))
  (:default-initargs :code :catalog-model-image-pixel-budget)
  (:documentation
   "A catalog entry's `imagePixelBudget' is neither `:LOW' nor a positive safe
integer.

The tag is the provider's own coarse preset, kept beside the exact count.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s imagePixelBudget must be \"low\" or a positive safe integer"
                     (catalog-model-image-pixel-budget-error-id condition)))))

(define-condition catalog-model-image-max-bytes-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-image-max-bytes-error-id))
  (:default-initargs :code :catalog-model-image-max-bytes)
  (:documentation
   "A catalog entry's `imageMaxBytes' is not a positive safe integer.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s imageMaxBytes must be a positive safe integer"
                     (catalog-model-image-max-bytes-error-id condition)))))

(define-condition catalog-model-system-prompt-update-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-system-prompt-update-error-id))
  (:default-initargs :code :catalog-model-system-prompt-update)
  (:documentation
   "A catalog entry's `systemPromptUpdate' is not `:IN-HISTORY'.

A dynamic configuration update reaches this check without schema validation, so
the check is repeated here.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: catalog model ~s systemPromptUpdate must be \"in-history\" when present"
                     (catalog-model-system-prompt-update-error-id condition)))))

(define-condition catalog-model-duplicate-error (llm-deepseek-error)
  ((id :initarg :id :reader catalog-model-duplicate-error-id))
  (:default-initargs :code :catalog-model-duplicate)
  (:documentation
   "Two catalog entries claim the same id.

The second one is refused, because a lookup by id would otherwise answer whichever
came last without saying so.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: duplicate catalog model ~s"
                     (catalog-model-duplicate-error-id condition)))))

;;; ---------------------------------------------------------------------------
;;; The connection options
;;; ---------------------------------------------------------------------------

(define-condition unsupported-protocol-error (llm-deepseek-error)
  ()
  (:default-initargs :code :unsupported-protocol)
  (:documentation
   "A configuration names a wire protocol this adapter does not implement.

The refusal does not repeat the value: the message names the two it does
implement, which is the thing a reader has to change to.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: protocol must be chat-completions or messages" stream))))

(define-condition reasoning-effort-with-thinking-disabled-error (llm-deepseek-error)
  ()
  (:default-initargs :code :reasoning-effort-with-thinking-disabled)
  (:documentation
   "Thinking is disabled and a reasoning effort other than \"off\" is configured.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: only reasoningEffort \"off\" can be configured when thinking is disabled"
                           stream))))

(define-condition reasoning-effort-invalid-error (llm-deepseek-error)
  ()
  (:default-initargs :code :reasoning-effort-invalid)
  (:documentation
   "A configured reasoning effort is not one of the four ids.

The effort is a string rather than a keyword because EIKONAL.HARNESS.LLM.LLM declares the
ids, so the refusal cannot name the value without the same spelling question.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: reasoningEffort must be off, low, high, or max" stream))))

(define-condition thinking-mode-invalid-error (llm-deepseek-error)
  ()
  (:default-initargs :code :thinking-mode-invalid)
  (:documentation
   "A configured thinking policy is neither `:ENABLED' nor `:DISABLED'.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: thinking must be enabled or disabled" stream))))

(define-condition default-context-window-invalid-error (llm-deepseek-error)
  ()
  (:default-initargs :code :default-context-window-invalid)
  (:documentation
   "The configured default context window is not a positive integer.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: defaultContextWindow must be a positive integer" stream))))

(define-condition configuration-not-positive-safe-integer-error (llm-deepseek-error)
  ((name :initarg :name :reader configuration-not-positive-safe-integer-error-name))
  (:default-initargs :code :configuration-not-positive-safe-integer)
  (:documentation
   "A configured count is not a positive integer a JavaScript reader represents
exactly.

One class for the seven options this sentence refuses — the token cap, the
request-size cap, the two byte quanta, the inline-image cap and its quantum, and
the image count — because only NAME tells them apart.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: ~a must be a positive safe integer"
                     (configuration-not-positive-safe-integer-error-name condition)))))

(define-condition configuration-not-positive-finite-error (llm-deepseek-error)
  ((name :initarg :name :reader configuration-not-positive-finite-error-name))
  (:default-initargs :code :configuration-not-positive-finite)
  (:documentation
   "A configured duration is not a positive finite number.

The two durations this refuses — the stream idle timeout and the Files API
timeout — share one sentence, so they share one class.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: ~a must be a positive finite number"
                     (configuration-not-positive-finite-error-name condition)))))

(define-condition configuration-exceeds-cap-error (llm-deepseek-error)
  ((name :initarg :name :reader configuration-exceeds-cap-error-name)
   (cap :initarg :cap :reader configuration-exceeds-cap-error-cap))
  (:default-initargs :code :configuration-exceeds-cap)
  (:documentation
   "A configured quantum is larger than the limit it divides.

NAME is the quantum and CAP the limit, and the pair differs at each of the three
sites: bytes against the request-size cap, inline bytes against the inline cap,
and counts against the image cap.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: ~a must not exceed ~a"
                     (configuration-exceeds-cap-error-name condition)
                     (configuration-exceeds-cap-error-cap condition)))))

(define-condition configuration-not-in-range-error (llm-deepseek-error)
  ((name :initarg :name :reader configuration-not-in-range-error-name)
   (low :initarg :low :reader configuration-not-in-range-error-low)
   (high :initarg :high :reader configuration-not-in-range-error-high))
  (:default-initargs :code :configuration-not-in-range)
  (:documentation
   "A configured integer lies outside the inclusive range its own sentence states.

NAME is the option and LOW and HIGH the bounds; the expiry window and the quota
cleanup batch are refused by the same sentence with different bounds.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: ~a must be an integer from ~a through ~a"
                     (configuration-not-in-range-error-name condition)
                     (configuration-not-in-range-error-low condition)
                     (configuration-not-in-range-error-high condition)))))

(define-condition file-refresh-margin-invalid-error (llm-deepseek-error)
  ()
  (:default-initargs :code :file-refresh-margin-invalid)
  (:documentation
   "The refresh margin is negative, or not below the expiry window.

The two bounds are stated in terms of another option rather than as numbers, which
is why this is not the range refusal.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: fileRefreshMarginSeconds must be a non-negative integer below fileExpiresAfterSeconds"
                           stream))))

(define-condition messages-base-url-invalid-error (llm-deepseek-error)
  ()
  (:default-initargs :code :messages-base-url-invalid)
  (:documentation
   "A Messages-protocol root is not an HTTP(S) root without credentials, query, or
fragment.

The refusal is this port's own hand-read of the authority — `new URL(baseURL)' is
what the original asks — so it is also the one place the two differ, on a bare
trailing `?'.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: Messages baseURL must be an HTTP(S) root without credentials, query, or fragment"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The seams a host supplies
;;; ---------------------------------------------------------------------------

(define-condition missing-http-transport-error (llm-deepseek-error)
  ()
  (:default-initargs :code :missing-http-transport)
  (:documentation
   "A request reached the default transport, so no host supplied one.

A platform global upstream, a value here: the refusal names the value to supply
rather than reading a failed connection.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "llm-deepseek: no HTTP transport is installed; supply a :FETCH function"
                           stream))))

(define-condition attachment-store-read-error (llm-deepseek-error)
  ((store :initarg :store :reader attachment-store-read-error-store))
  (:default-initargs :code :attachment-store-read)
  (:documentation
   "The attachment store a host supplied cannot produce request image bytes.

The default method of ATTACHMENT-STORE-READ-IMAGE-REQUEST signals this, because a
store that cannot produce request bytes cannot serve image input at all.
STORE is the value the host supplied, named so the diagnostic can point at it.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: attachment store ~s cannot read a request image"
                     (attachment-store-read-error-store condition)))))

;;; ---------------------------------------------------------------------------
;;; The image token calculator
;;; ---------------------------------------------------------------------------

(define-condition image-token-grid-unavailable-error (llm-deepseek-error)
  ((width :initarg :width :reader image-token-grid-unavailable-error-width)
   (height :initarg :height :reader image-token-grid-unavailable-error-height))
  (:default-initargs :code :image-token-grid-unavailable)
  (:documentation
   "No grid in the provider's patch lattice fits the image token budget.

The solved aspect-preserving grid is itself over budget, which the calculator
cannot fix by choosing differently.")
  (:report (lambda (condition stream)
             (format stream "deepseek image tokens: no grid fits the token budget for ~ax~a"
                     (image-token-grid-unavailable-error-width condition)
                     (image-token-grid-unavailable-error-height condition)))))

(define-condition image-resize-nonconvergence-error (llm-deepseek-error)
  ((width :initarg :width :reader image-resize-nonconvergence-error-width)
   (height :initarg :height :reader image-resize-nonconvergence-error-height))
  (:default-initargs :code :image-resize-nonconvergence)
  (:documentation
   "The scale-pad-project pass did not reach a fixpoint within its iteration bound.

The bound is the original's; reaching it means the two dimensions are outside
anything the calculator was written for.")
  (:report (lambda (condition stream)
             (format stream "deepseek image tokens: resize did not converge for ~ax~a"
                     (image-resize-nonconvergence-error-width condition)
                     (image-resize-nonconvergence-error-height condition)))))

;;; ---------------------------------------------------------------------------
;;; The transport boundary (P4)
;;; ---------------------------------------------------------------------------
;;; These are the failures the provider transport itself produces: a socket that
;;; reset, a TLS handshake that failed, a stream that went silent past the idle
;;; bound, or a body that stopped before its protocol sentinel.  They used to be
;;; projected to one generic LLM-ERROR whose only fact was the string code
;;; TRANSPORT or TIMEOUT.  The family below keeps the same codes (the terminal
;;; chunk projection is a wire contract) but gives a handler a class to match and
;;; a cause to read, and the adapters offer RETRY-TRANSPORT-REQUEST and
;;; USE-TRANSPORT-FALLBACK from the same dynamic extent.  With no handler the
;;; typed condition propagates exactly as the old LLM-ERROR did, so the service
;;; boundary still projects it into the terminal `:finish' chunk.

(define-condition transport-failure (llm-error)
  ((endpoint :initarg :endpoint :initform nil :reader transport-failure-endpoint)
   (operation :initarg :operation :initform nil :reader transport-failure-operation))
  (:documentation
   "Base for a failure of the provider transport itself.

ENDPOINT is the base URL the request was aimed at and OPERATION the protocol
entry point (`:chat-completions', `:messages').  The family inherits LLM-ERROR so
a caller that already routes on the provider-neutral code keeps working: the
generic disconnect keeps TRANSPORT, an idle or start timeout keeps TIMEOUT, and a
body cut before its sentinel keeps STREAM_CLOSED.  The inherited CAUSE slot holds
the transport's own condition, which is the only place the socket, TLS, or
library reason survives."))

(define-condition transport-disconnect-error (transport-failure)
  ()
  (:default-initargs :code "TRANSPORT")
  (:documentation
   "The transport failed before a response could be trusted.

This is the generic arm: a reset connection, a failed handshake, or a library
error.  It is separate from the timeout arms because the recovery question is
different — a disconnect may be transient, while a spent idle bound usually is
not."))

(define-condition transport-timeout-error (transport-failure)
  ((phase :initarg :phase :initform :idle :reader transport-timeout-error-phase))
  (:default-initargs :code "TIMEOUT")
  (:documentation
   "The transport waited out one of the request's own bounds.

PHASE is `:idle' when the provider stopped sending between chunks, and `:start'
when the request body write or the response head never completed.  Both keep the
retryable TIMEOUT code the durable retry policy already knows."))

(define-condition transport-stream-truncated-error (transport-failure)
  ()
  (:default-initargs :code "STREAM_CLOSED")
  (:documentation
   "The response body ended before its protocol's terminal sentinel.

A chat-completions stream ends with `[DONE]` and a Messages stream ends with
`message_stop`; a body that stops short is a disconnect the provider reported as a
successful response, which is why it is its own class rather than a generic
stream-closed translation failure."))

(defun make-transport-failure (class message &rest initargs)
  "Build one transport condition of CLASS carrying MESSAGE and INITARGS.

The adapters use this rather than MAKE-LLM-ERROR because the family has slots the
generic constructor does not know about; MESSAGE and CODE are still validated the
way every LLM-ERROR is, by the class defaults and the read below."
  (unless (and (stringp message) (plusp (length message)))
    (error 'eikonal.harness.native.llm:llm-error-member-not-non-empty-string-error
           :member "message"))
  (apply #'make-condition class :message message initargs))
