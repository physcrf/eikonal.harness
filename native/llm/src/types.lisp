;;;; types.lisp --- the provider-neutral message and streaming vocabulary
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/types.ts).
;;;;
;;;; Upstream this file is almost entirely types, and a TypeScript interface has
;;;; no runtime presence.  What survives is the vocabulary of keys, so the
;;;; shapes are written out once here and the accessors below are what a reader
;;;; uses in place of the original's property reads.
;;;;
;;;;   content block   (:type :text :text "…")
;;;;                   (:type :reasoning :text "…")
;;;;                   (:type :image :attachment REF :offloaded t)
;;;;                   (:type :file :attachment REF)
;;;;                   (:type :tool-call :id "c1" :name "read" :arguments "{}")
;;;;                   (:type :tool-result :tool-call-id "c1" :content (BLOCK…)
;;;;                    :is-error nil)
;;;;   attachment ref  image  (:attachment-id "sha256:…" :media-type "image/png"
;;;;                            :bytes 4000 :width 8 :height 8 :name "x.png")
;;;;                   file   (:attachment-id "sha256:…" :name "x.txt" :bytes 42)
;;;;   stream chunk    (:type :block-start :index 0 :block-type :text)
;;;;                   (:type :text-delta :index 0 :text "…")
;;;;                   (:type :reasoning-delta :index 0 :text "…")
;;;;                   (:type :tool-call-delta :index 0 :id "c1" :name "read"
;;;;                    :arguments-delta "…")
;;;;                   (:type :block-end :index 0 :block BLOCK)
;;;;                   (:type :usage :usage USAGE)
;;;;                   (:type :finish :reason REASON :replay-state ENVELOPE)
;;;;   token usage     (:input-tokens 10 :output-tokens 5 :total-tokens 15 …)
;;;;   finish reason   (:kind :stop) (:kind :tool-calls) (:kind :max-tokens)
;;;;                   (:kind :aborted :failure FAILURE)
;;;;                   (:kind :error :failure FAILURE)
;;;;   replay envelope (:response X :blocks ("…" …))
;;;;   llm failure     (:message "…" :code "…" :status 429
;;;;                    :provider-retry-after-ms 1000 :request-id "…"
;;;;                    :offload-images 2)
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The five branded ids are not ported
;;;;     `brand.ts` declares MessageId, ToolCallId, ProviderRequestId,
;;;;     LlmAttemptId, and ReasoningEffortId, each a `Branded<…>` string with a
;;;;     constructor that is an identity cast.  A Common Lisp string is a
;;;;     string, so each constructor would be IDENTITY, and none of the five has
;;;;     a caller in this package or in any ported one: the two places upstream
;;;;     casts — minting a message id from a uuid and falling back to a
;;;;     `call-<index>` tool-call id — write the string directly here.  Keeping
;;;;     them would also cost the reader its name, since `MessageId(id)` and
;;;;     `message.id` both hyphenate to MESSAGE-ID and CL tells them apart by
;;;;     nothing.  Contrast EIKONAL.HARNESS.SPILL.SPILL's SPILL-LOCATOR, which is kept: a
;;;;     backend implementor calls it, so it has a caller to serve.
;;;;
;;;;   Optional members are absent keys
;;;;     `offloaded?: true` and `isError?: boolean` have no undefined here.  An
;;;;     absent key and a key holding NIL read the same through these accessors,
;;;;     which is harmless because nothing in this package distinguishes them;
;;;;     see MESSAGE.LISP's CREATE-TOOL-RESULT-MESSAGE.
;;;;
;;;;   The tag key is :TYPE
;;;;     A union member's discriminant is a keyword under the key :TYPE, and the
;;;;     finish reason's is :KIND, matching the original's two field names.
;;;;
;;;;   A close reason's failure is nested
;;;;     `{kind: 'aborted', failure}` carries the whole LlmFailure, so
;;;;     FINISH-REASON-FAILURE reads it rather than flattening it into the
;;;;     reason.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; The JSON number bounds
;;; ---------------------------------------------------------------------------

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer JavaScript represents exactly as a Number.")

(defun %safe-integer-p (value)
  "Whether VALUE is an integer a JavaScript reader represents exactly.

A Common Lisp integer is exact whatever its size, so this bound is not about
arithmetic here.  It is about the boundary: a durable record is JSON that a
JavaScript consumer reads, and a timestamp or a gap above +MAX-SAFE-INTEGER+
would arrive there rounded.  The check is kept for that reason, which is why
EIKONAL.HARNESS.UTIL.TIMEOUT's MAX_TIMER_DELAY_MS was dropped instead — that one existed
only because Node's `setTimeout` clamps, and nothing here clamps."
  (and (integerp value) (<= (abs value) +max-safe-integer+)))

(defun %finite-real-p (value)
  "Whether VALUE is a real number the original's `Number.isFinite` admits.

That test is false for a non-number and for an infinity or a NaN, and true for
every finite double.  A ratio is finite here and has no JavaScript counterpart
at all, so it is admitted: the callers use the test to reject a nonsensical
delay, not to prove a JSON spelling."
  (or (rationalp value)
      (and (floatp value)
           (not (or (sb-ext:float-infinity-p value)
                    (sb-ext:float-nan-p value))))))

;;; ---------------------------------------------------------------------------
;;; Text predicates matching JavaScript
;;; ---------------------------------------------------------------------------

(defparameter +javascript-whitespace+
  (let ((set (make-hash-table :test #'eql)))
    (dolist (code '(#x09 #x0a #x0b #x0c #x0d #x20 #xa0 #x1680 #x2028 #x2029
                    #x202f #x205f #x3000 #xfeff))
      (setf (gethash code set) t))
    (loop for code from #x2000 to #x200a do (setf (gethash code set) t))
    set)
  "The code points JavaScript's `\\s` matches, which `\\S` is the complement of.

The set is written out because CL has no portable WHITESPACEP and CL-PPCRE's
`\\s` is ASCII only.  The difference matters here: a lone non-breaking space is
what a model sometimes streams as a whole reasoning delta, and the classification
readers in ASSISTANT-STREAM.LISP have to call it invisible.")

(defun %whitespace-p (character)
  "Whether CHARACTER is one +JAVASCRIPT-WHITESPACE+ holds."
  (and (gethash (char-code character) +javascript-whitespace+) t))

(defun %has-non-whitespace (string)
  "Whether STRING holds a character JavaScript's `\\S` matches.

This is the original's `/\\S/.test(text)`, whose callers ask whether a fragment
carries anything a reader would see."
  (loop for character across string
        thereis (not (%whitespace-p character))))

(defun %trim (string)
  "STRING without leading or trailing JavaScript whitespace.

`String.prototype.trim` strips the same set `\\s` matches, so a credential that
arrives with a trailing newline from a `.env` line is trimmed of it."
  (let ((start 0)
        (end (length string)))
    (loop while (and (< start end) (%whitespace-p (char string start)))
          do (incf start))
    (loop while (and (> end start) (%whitespace-p (char string (1- end))))
          do (decf end))
    (subseq string start end)))

;;; ---------------------------------------------------------------------------
;;; Content blocks
;;; ---------------------------------------------------------------------------

(defgeneric content-block-type (block)
  (:documentation "The tag BLOCK is discriminated by, one of the keys of the block map.

Upstream's ContentBlockMap is merge-extensible, so an unrecognized tag is a
block a plugin added rather than a malformed one.  Every switch over this value
therefore has to say what it does with an unknown tag rather than assume the
core six."))

(defmethod content-block-type (block)
  (getf block :type))

(defgeneric content-block-text (block)
  (:documentation "The text a :TEXT or :REASONING BLOCK carries."))

(defmethod content-block-text (block)
  (getf block :text))

(defun content-block-attachment (block)
  "The durable attachment reference an :IMAGE or :FILE BLOCK carries."
  (getf block :attachment))

(defun content-block-offloaded-p (block)
  "Whether an :IMAGE BLOCK was offloaded to fit a request image budget.

Upstream the member is `offloaded?: true`, so a present-but-false value cannot
arise and this reads the key alone."
  (getf block :offloaded))

(defgeneric content-block-id (block)
  (:documentation "The provider-issued call id a :TOOL-CALL BLOCK carries."))

(defmethod content-block-id (block)
  (getf block :id))

(defgeneric content-block-name (block)
  (:documentation "The tool name a :TOOL-CALL BLOCK carries."))

(defmethod content-block-name (block)
  (getf block :name))

(defgeneric content-block-arguments (block)
  (:documentation "The raw JSON argument string a :TOOL-CALL BLOCK carries."))

(defmethod content-block-arguments (block)
  (getf block :arguments))

(defun content-block-tool-call-id (block)
  "The call id a :TOOL-RESULT BLOCK correlates with."
  (getf block :tool-call-id))

(defun content-block-content (block)
  "The nested blocks a :TOOL-RESULT BLOCK carries."
  (getf block :content))

(defun content-block-error-p (block)
  "Whether a :TOOL-RESULT BLOCK reports a failed call.

`:IS-ERROR' is the released session format's field, so a block read back out of a
log carries it; `:ERROR-P' is read too because this port wrote that spelling
before the two were reconciled, and a log already on disk is not repaired by
refusing to read it."
  (or (getf block :is-error)
      (getf block :error-p)))

;;; ---------------------------------------------------------------------------
;;; Attachment references
;;; ---------------------------------------------------------------------------
;;; These shapes belong to @deepseek-ai/dsh-attachment upstream, which this port
;;; does not have yet.  They live here because CONTENT.LISP reads them and this
;;; is the package that reads them; they move to eikonal.harness.attachment when it lands.

(defun attachment-ref-attachment-id (ref)
  "The opaque storage identifier REF names.

It is a digest, never a filesystem path or a bearer URL, which is why the text
CONTENT.LISP renders may quote it."
  (getf ref :attachment-id))

(defun attachment-ref-name (ref)
  "The optional display name REF carries, stripped of local path information."
  (getf ref :name))

(defun attachment-ref-bytes (ref)
  "The exact encoded byte length REF reports."
  (getf ref :bytes))

(defun attachment-ref-width (ref)
  "The intrinsic encoded width in pixels an image REF reports."
  (getf ref :width))

(defun attachment-ref-height (ref)
  "The intrinsic encoded height in pixels an image REF reports."
  (getf ref :height))

(defun attachment-ref-media-type (ref)
  "The media type an image REF reports, verified from the stored bytes."
  (getf ref :media-type))

;;; ---------------------------------------------------------------------------
;;; Stream chunks
;;; ---------------------------------------------------------------------------

(defgeneric stream-chunk-type (chunk)
  (:documentation "The tag CHUNK is discriminated by, one of the seven streaming members."))

(defmethod stream-chunk-type (chunk)
  (getf chunk :type))

(defgeneric stream-chunk-index (chunk)
  (:documentation "The block index CHUNK addresses.

Block indexes are what correlate interleaved deltas, so every delta and both
block boundaries carry one."))

(defmethod stream-chunk-index (chunk)
  (getf chunk :index))

(defgeneric stream-chunk-block-type (chunk)
  (:documentation "The block tag a :BLOCK-START CHUNK declares."))

(defmethod stream-chunk-block-type (chunk)
  (getf chunk :block-type))

(defgeneric stream-chunk-text (chunk)
  (:documentation "The fragment a :TEXT-DELTA or :REASONING-DELTA CHUNK carries."))

(defmethod stream-chunk-text (chunk)
  (getf chunk :text))

(defgeneric stream-chunk-id (chunk)
  (:documentation "The provider-issued call id a :TOOL-CALL-DELTA CHUNK carries."))

(defmethod stream-chunk-id (chunk)
  (getf chunk :id))

(defgeneric stream-chunk-name (chunk)
  (:documentation "The optional tool name a :TOOL-CALL-DELTA CHUNK carries.

A provider usually names the tool on the first delta of a call and omits it
after, which is why the accumulator compares presence as well as value; see
ASSISTANT-STREAM.LISP."))

(defmethod stream-chunk-name (chunk)
  (getf chunk :name))

(defgeneric stream-chunk-arguments-delta (chunk)
  (:documentation "The raw JSON fragment a :TOOL-CALL-DELTA CHUNK carries."))

(defmethod stream-chunk-arguments-delta (chunk)
  (getf chunk :arguments-delta))

(defgeneric stream-chunk-block (chunk)
  (:documentation "The assembled block a :BLOCK-END CHUNK carries, which is authoritative."))

(defmethod stream-chunk-block (chunk)
  (getf chunk :block))

(defgeneric stream-chunk-usage (chunk)
  (:documentation "The accounting a :USAGE CHUNK carries."))

(defmethod stream-chunk-usage (chunk)
  (getf chunk :usage))

(defgeneric stream-chunk-reason (chunk)
  (:documentation "The stop reason a :FINISH CHUNK carries."))

(defmethod stream-chunk-reason (chunk)
  (getf chunk :reason))

(defgeneric stream-chunk-replay-state (chunk)
  (:documentation "The optional adapter-private replay envelope a :FINISH CHUNK carries."))

(defmethod stream-chunk-replay-state (chunk)
  (getf chunk :replay-state))

;;; ---------------------------------------------------------------------------
;;; Token accounting
;;; ---------------------------------------------------------------------------

(defun token-usage-input-tokens (usage)
  "The uncached input token count USAGE reports.

Counts are disjoint: cached input is reported separately, so billed input is the
sum of this, the cache-read count, and the cache-write count."
  (getf usage :input-tokens))

(defun token-usage-output-tokens (usage)
  "The output token count USAGE reports."
  (getf usage :output-tokens))

(defun token-usage-total-tokens (usage)
  "The exact full-call total USAGE reports, or NIL when unavailable."
  (getf usage :total-tokens))

(defun token-usage-cache-read-tokens (usage)
  "The cached-input read count USAGE reports, or NIL."
  (getf usage :cache-read-tokens))

(defun token-usage-cache-write-tokens (usage)
  "The cached-input write count USAGE reports, or NIL."
  (getf usage :cache-write-tokens))

(defun token-usage-reasoning-tokens (usage)
  "The reasoning token count USAGE reports, or NIL."
  (getf usage :reasoning-tokens))

;;; ---------------------------------------------------------------------------
;;; Finish reasons
;;; ---------------------------------------------------------------------------

(defun finish-reason-kind (reason)
  "The kind REASON is discriminated by, one of the keys of the finish map."
  (getf reason :kind))

(defun finish-reason-failure (reason)
  "The failure an :ABORTED or :ERROR REASON carries, NIL for the other kinds."
  (getf reason :failure))

;;; ---------------------------------------------------------------------------
;;; Replay envelopes and failures
;;; ---------------------------------------------------------------------------

(defun replay-envelope-response (envelope)
  "The response-level adapter-private metadata ENVELOPE carries."
  (getf envelope :response))

(defun replay-envelope-blocks (envelope)
  "The per-block adapter-private metadata ENVELOPE carries, or NIL.

Absence and an empty list are different answers: an adapter whose metadata is
independent of block structure omits the member, and the envelope then passes
through assembly unchanged.  See ASSEMBLER.LISP."
  (getf envelope :blocks))

(defun llm-failure-message (failure)
  "The human-readable FAILURE summary."
  (getf failure :message))

(defun llm-failure-code (failure)
  "The stable machine-routing code FAILURE carries.

Route on this, never by parsing the message."
  (getf failure :code))

(defun llm-failure-status (failure)
  "The HTTP status FAILURE reports, or NIL."
  (getf failure :status))

(defun llm-failure-provider-retry-after-ms (failure)
  "The provider-requested delay FAILURE reports in milliseconds, or NIL."
  (getf failure :provider-retry-after-ms))

(defun llm-failure-request-id (failure)
  "The opaque provider-issued request id FAILURE carries, or NIL."
  (getf failure :request-id))

(defun llm-failure-offload-images (failure)
  "How many more oldest image occurrences FAILURE asks to offload, or NIL.

It is present only alongside the :IMAGE-OFFLOAD-REQUIRED code."
  (getf failure :offload-images))
