;;;; errors.lisp --- the refusals this module authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites across llm/llm/src.  The
;;;; original throws an undifferentiated `Error' at every one of them, so the only
;;;; thing a caller can match is the wording.  Each refusal therefore gets a
;;;; condition class here, the collection CORDIS already performed for property
;;;; access and CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, LLM/DEEPSEEK,
;;;; and CORE/TOOLS for their own modules, and the reports reproduce that wording
;;;; exactly: the text is what a surface renders, what a durable reader reports
;;;; when it refuses a malformed stream, and what every test in this module
;;;; matches with `search'.
;;;;
;;;; Three families this file does not touch.  HARNESS.ERROR and LLM-ERROR predate
;;;; it: an adapter failure is a typed, code-carrying failure a caller routes on,
;;;; and the thirty-one LLM-ERROR sites in SERVICE.LISP build one through
;;;; MAKE-LLM-ERROR.  The five argument checks inside MAKE-LLM-ERROR and
;;;; ADAPTER-STREAM's unimplemented default are not that: the original signal a
;;;; plain Error from them, before there is a failure to classify.  What is here
;;;; is the class of refusal that had no type at all.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  LLM-VOCABULARY-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE and
;;;;     LLM-DEEPSEEK-ERROR-CODE already set; no caller parses a report.  The base
;;;;     inherits the bare `error' rather than HARNESS.ERROR, for the reason
;;;;     CORE/TOOLS' file header gives: the original's `errorInfo' tests
;;;;     `instanceof HarnessError' and answers undefined for a plain Error, so a
;;;;     refusal filed under HARNESS.ERROR would acquire an `:info' member
;;;;     upstream never wrote, and EIKONAL.HARNESS.LLM.LLM's own error chain reads that root's
;;;;     `message' slot instead of the report.
;;;;   The base is named for the module, not for LLM-ERROR
;;;;     Every other module's base is `<module>-error'.  Here that name is taken:
;;;;     LLM-ERROR is the ported typed failure SERVICE.LISP already defines, and it
;;;;     is not this file's.  The base is named after what this system is — the
;;;;     provider-neutral LLM vocabulary and the service over it — so the family
;;;;     reads as "the refusals this module authors", which is what the classes
;;;;     under it are.  Three of them name LLM-ERROR in their reports because the
;;;;     message does, and none of them is an LLM-ERROR.
;;;;   A report is derived from the condition's own slots
;;;;     Most refusals name a value the caller needs — an offending timestamp, the
;;;;     chunk type whose text was not a string, the diagnostic path a policy
;;;;     error sits under — so that value is a slot and the report is computed
;;;;     from it, which is SESSION-PERSISTENCE's reading: one place a message can
;;;;     be wrong instead of two.  A refusal whose wording is fixed states the text
;;;;     in the report and takes no slots.
;;;;   One class where only a name in the sentence differs
;;;;     `tool-call-delta id', `name', and `argumentsDelta' are refused by one
;;;;     sentence with only the member's own name changed, so that name is a slot,
;;;;     which is LLM-DEEPSEEK's reading of its seven option names.  The same holds
;;;;     for the two `tool-call-chunks' members, the two delays in RETRY-POLICY,
;;;;     the three members MAKE-LLM-ERROR validates, and the three record shapes
;;;;     `%VALIDATE-RECORD' demands an exact key list of — there the record's own
;;;;     name and the key list it must state are both slots, which is CORE/SESSION's
;;;;     reading of its two count refusals.  Where the sentence itself differs the
;;;;     classes stay apart: `tool-call-chunks args must be a string array' names
;;;;     its record in lowercase where the run refusals interpolate a keyword, so
;;;;     the two do not share a sentence in the text a caller reads.
;;;;
;;;; One site is deliberately outside the family.  `%EMIT-ADAPTERS-UPDATED'
;;;; re-signals the condition a listener supplied with `(error invariant)', which
;;;; is a foreign failure this module did not author; filing it here would classify
;;;; it by where it happened to pass.  It was never a plain `(error "…")' and is
;;;; not counted among the sites this file collects.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition llm-vocabulary-error (error)
  ((code :initarg :code :reader llm-vocabulary-error-code))
  (:documentation
   "Base for every refusal this module authors itself, other than the typed
failures HARNESS.ERROR and LLM-ERROR already carry.

CODE is the stable machine-readable tag — `:assistant-stream-time-not-safe-integer',
`:retry-policy-mode' — and is what a caller routes on.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (llm-vocabulary-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The compact attempt stream
;;; ---------------------------------------------------------------------------

(define-condition assistant-stream-time-not-safe-integer-error (llm-vocabulary-error)
  ((value :initarg :value :reader assistant-stream-time-not-safe-integer-error-value))
  (:default-initargs :code :assistant-stream-time-not-safe-integer)
  (:documentation
   "A stream timestamp is not an integer a JavaScript reader represents exactly.

VALUE is the offending value, named because this is the one admission check whose
text reports it alongside the requirement.")
  (:report (lambda (condition stream)
             (format stream "Assistant stream time must be a safe integer, got ~a"
                     (assistant-stream-time-not-safe-integer-error-value condition)))))

(define-condition assistant-stream-index-not-safe-integer-error (llm-vocabulary-error)
  ((label :initarg :label :reader assistant-stream-index-not-safe-integer-error-label))
  (:default-initargs :code :assistant-stream-index-not-safe-integer)
  (:documentation
   "A block index is negative, or not a safe integer.

LABEL is what the caller calls the index — a chunk type while admitting deltas, the
record's own type while validating a durable stream — so one check serves both.")
  (:report (lambda (condition stream)
             (format stream "~a index must be a non-negative safe integer"
                     (assistant-stream-index-not-safe-integer-error-label condition)))))

(define-condition assistant-stream-chunk-not-lossless-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :assistant-stream-chunk-not-lossless)
  (:documentation
   "A chunk about to be stored is not losslessly JSON-serializable.

The refusal names no value because the whole chunk is what a JSON writer would
mangle, and the accumulator's contract is that a published chunk is the one that
came back out of the detaching copy.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "Assistant stream chunk must be losslessly JSON-serializable"
                           stream))))

(define-condition assistant-stream-text-not-string-error (llm-vocabulary-error)
  ((type :initarg :type :reader assistant-stream-text-not-string-error-type))
  (:default-initargs :code :assistant-stream-text-not-string)
  (:documentation
   "A text or reasoning delta carries no string to pack.

TYPE is the chunk's own type tag, which is what tells the two apart without saying
which one the caller's message actually was.")
  (:report (lambda (condition stream)
             (format stream "~a text must be a string"
                     (assistant-stream-text-not-string-error-type condition)))))

(define-condition tool-call-delta-member-not-string-error (llm-vocabulary-error)
  ((member :initarg :member :reader tool-call-delta-member-not-string-error-member))
  (:default-initargs :code :tool-call-delta-member-not-string)
  (:documentation
   "A tool-call delta states an id, a name, or an argument fragment that is not a
string.

One class for the three members because the sentence is one sentence with the
member's own name in it: MEMBER is `id', `name', or `argumentsDelta'.")
  (:report (lambda (condition stream)
             (format stream "tool-call-delta ~a must be a string"
                     (tool-call-delta-member-not-string-error-member condition)))))

(define-condition assistant-stream-dt-not-safe-integers-error (llm-vocabulary-error)
  ((label :initarg :label :reader assistant-stream-dt-not-safe-integers-error-label))
  (:default-initargs :code :assistant-stream-dt-not-safe-integers)
  (:documentation
   "A packed run's gap vector holds something that is not a safe integer.

LABEL is the record's own type, because the refusal is reported while validating a
durable record rather than while admitting a delta.")
  (:report (lambda (condition stream)
             (format stream "~a dt must contain safe integers"
                     (assistant-stream-dt-not-safe-integers-error-label condition)))))

(define-condition assistant-stream-dt-length-error (llm-vocabulary-error)
  ((label :initarg :label :reader assistant-stream-dt-length-error-label))
  (:default-initargs :code :assistant-stream-dt-length)
  (:documentation
   "A packed run states a gap count that is not one less than its fragment count.

LABEL is the record's own type.  The misalignment is refused because a reader
reconstructs one member time per gap.")
  (:report (lambda (condition stream)
             (format stream "~a dt length must be one less than its members"
                     (assistant-stream-dt-length-error-label condition)))))

(define-condition assistant-stream-member-times-not-safe-integers-error (llm-vocabulary-error)
  ((label :initarg :label :reader assistant-stream-member-times-not-safe-integers-error-label))
  (:default-initargs :code :assistant-stream-member-times-not-safe-integers)
  (:documentation
   "Adding a run's gaps to its first timestamp leaves the safe range partway.

LABEL is the record's own type.  The cumulative check is what a reader would
otherwise walk off the end of, so it is refused at the durable boundary instead.")
  (:report (lambda (condition stream)
             (format stream "~a member times must stay safe integers"
                     (assistant-stream-member-times-not-safe-integers-error-label condition)))))

(define-condition assistant-stream-record-not-object-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :assistant-stream-record-not-object)
  (:documentation
   "A durable stream holds a member that is not a record at all.

The refusal cannot name the value, because the type tag it would read is what is
missing.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "Assistant stream record must be an object" stream))))

(define-condition assistant-stream-record-keys-error (llm-vocabulary-error)
  ((type :initarg :type :reader assistant-stream-record-keys-error-type)
   (keys :initarg :keys :reader assistant-stream-record-keys-error-keys))
  (:default-initargs :code :assistant-stream-record-keys)
  (:documentation
   "A record's member set is not exactly the set its type requires.

One class for the three record shapes because the sentence is one sentence with
two interpolations in it: TYPE names the record and KEYS the members it must
state.  TYPE is passed already spelled the way the text shows it — a keyword for
the two packed-run shapes, the literal `chunk' for the raw one — and KEYS is the
list the directive renders, because counting the members first is what refuses an
extra one, which is how a record written by a newer producer is refused rather
than silently half-read.")
  (:report (lambda (condition stream)
             (format stream "~a Assistant stream record must contain exactly ~{~a~^, ~}"
                     (assistant-stream-record-keys-error-type condition)
                     (assistant-stream-record-keys-error-keys condition)))))

(define-condition assistant-stream-texts-not-string-array-error (llm-vocabulary-error)
  ((type :initarg :type :reader assistant-stream-texts-not-string-array-error-type))
  (:default-initargs :code :assistant-stream-texts-not-string-array)
  (:documentation
   "A packed run's fragments are not a vector of strings.

TYPE is the record's own type.  The check is what a reader trusts in place of
re-testing every fragment it unpacks.")
  (:report (lambda (condition stream)
             (format stream "~a texts must be a string array"
                     (assistant-stream-texts-not-string-array-error-type condition)))))

(define-condition assistant-stream-texts-empty-error (llm-vocabulary-error)
  ((type :initarg :type :reader assistant-stream-texts-empty-error-type))
  (:default-initargs :code :assistant-stream-texts-empty)
  (:documentation
   "A packed run holds no fragment at all.

TYPE is the record's own type.  An empty run states a member time its gap vector
cannot account for, so it is refused rather than read as an empty text.")
  (:report (lambda (condition stream)
             (format stream "~a texts must be non-empty"
                     (assistant-stream-texts-empty-error-type condition)))))

(define-condition tool-call-chunks-args-not-string-array-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :tool-call-chunks-args-not-string-array)
  (:documentation
   "A packed tool-call run's argument fragments are not a vector of strings.

The sentence names its record in lowercase rather than interpolating the type tag,
which is why this is not the run refusal above sharing the wording.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool-call-chunks args must be a string array" stream))))

(define-condition tool-call-chunks-args-empty-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :tool-call-chunks-args-empty)
  (:documentation
   "A packed tool-call run holds no argument fragment.

An empty one states a member time its gap vector cannot account for, exactly as an
empty text run does.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool-call-chunks args must be non-empty" stream))))

(define-condition tool-call-chunks-member-not-non-empty-string-error (llm-vocabulary-error)
  ((member :initarg :member :reader tool-call-chunks-member-not-non-empty-string-error-member))
  (:default-initargs :code :tool-call-chunks-member-not-non-empty-string)
  (:documentation
   "A packed tool-call run's id, or its stated name, is empty or not a string.

One class for both members because the sentence is one sentence with the member's
own name in it: MEMBER is `id' or `name'.  A run that states no name at all is
legal — the provider named the tool on an earlier delta — so the name check only
fires on a name the record actually carries.")
  (:report (lambda (condition stream)
             (format stream "tool-call-chunks ~a must be a non-empty string"
                     (tool-call-chunks-member-not-non-empty-string-error-member condition)))))

(define-condition assistant-stream-raw-chunk-not-lossless-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :assistant-stream-raw-chunk-not-lossless)
  (:documentation
   "A raw record's chunk cannot survive a round trip through JSON.

The refusal names no value, and it is raised from both arms of the detaching copy:
a chunk that is not an object at all, and one the copy itself refuses.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "Assistant stream raw chunk must be a lossless JSON object"
                           stream))))

(define-condition assistant-stream-record-unsupported-error (llm-vocabulary-error)
  ((type :initarg :type :reader assistant-stream-record-unsupported-error-type))
  (:default-initargs :code :assistant-stream-record-unsupported)
  (:documentation
   "A durable stream holds a record whose type tag this reader does not know.

TYPE is the tag, which is the whole of what the diagnostic can report; see the
file header of ASSISTANT-STREAM.LISP for why it prints as a keyword.")
  (:report (lambda (condition stream)
             (format stream "Unsupported Assistant stream record ~s"
                     (assistant-stream-record-unsupported-error-type condition)))))

;;; ---------------------------------------------------------------------------
;;; The block assembler
;;; ---------------------------------------------------------------------------

(define-condition block-assembler-invariant-error (llm-vocabulary-error)
  ((index :initarg :index :reader block-assembler-invariant-error-index))
  (:default-initargs :code :block-assembler-invariant)
  (:documentation
   "The assembler's partial table and its order vector disagree.

INDEX is where the lookup failed.  This is a bug in ASSEMBLER.LISP rather than a
malformed stream, which is why the report says invariant and the original keeps
the same accessor to say so.")
  (:report (lambda (condition stream)
             (format stream "BlockAssembler invariant violated: no partial for index ~a"
                     (block-assembler-invariant-error-index condition)))))

(define-condition incomplete-block-type-error (llm-vocabulary-error)
  ((block-type :initarg :block-type :reader incomplete-block-type-error-block-type))
  (:default-initargs :code :incomplete-block-type)
  (:documentation
   "An open block cannot be assembled from the deltas that reached it.

BLOCK-TYPE is the open tag.  A text, reasoning, or tool-call block completes from
its deltas; anything else — a plugin-added block — has no partial content to
assemble, which is what an adapter that opened one and never closed it produces.")
  (:report (lambda (condition stream)
             (format stream "cannot assemble incomplete block of type ~s"
                     (incomplete-block-type-error-block-type condition)))))

;;; ---------------------------------------------------------------------------
;;; The retry policy
;;; ---------------------------------------------------------------------------

(define-condition retry-policy-unknown-key-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-unknown-key-error-path)
   (key :initarg :key :reader retry-policy-unknown-key-error-key))
  (:default-initargs :code :retry-policy-unknown-key)
  (:documentation
   "A policy configuration states a key under a path that does not admit it.

PATH is the diagnostic path and KEY the key.  The refusal has its own separator —
a colon rather than the dot the member rules use — because the key is not a member
of the object at PATH, it is an unknown one.")
  (:report (lambda (condition stream)
             (format stream "~a: unknown key ~s"
                     (retry-policy-unknown-key-error-path condition)
                     (retry-policy-unknown-key-error-key condition)))))

(define-condition retry-policy-delay-not-positive-finite-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-delay-not-positive-finite-error-path)
   (member :initarg :member :reader retry-policy-delay-not-positive-finite-error-member))
  (:default-initargs :code :retry-policy-delay-not-positive-finite)
  (:documentation
   "A backoff delay is zero, negative, or not a finite real.

One class for both delays because the sentence is one sentence with the member's
own name in it: MEMBER is `initial-delay-ms' or `max-delay-ms'.  The timer ceiling
the original also applied is gone; see RETRY-POLICY.LISP's file header.")
  (:report (lambda (condition stream)
             (format stream "~a.~a must be a positive finite number"
                     (retry-policy-delay-not-positive-finite-error-path condition)
                     (retry-policy-delay-not-positive-finite-error-member condition)))))

(define-condition retry-policy-delay-order-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-delay-order-error-path))
  (:default-initargs :code :retry-policy-delay-order)
  (:documentation
   "The first backoff delay exceeds the maximum the same policy states.

The refusal names both members itself, so it takes neither as a slot.")
  (:report (lambda (condition stream)
             (format stream "~a.initial-delay-ms must be less than or equal to max-delay-ms"
                     (retry-policy-delay-order-error-path condition)))))

(define-condition retry-policy-jitter-ratio-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-jitter-ratio-error-path))
  (:default-initargs :code :retry-policy-jitter-ratio)
  (:documentation
   "The jitter ratio is outside the unit interval.")
  (:report (lambda (condition stream)
             (format stream "~a.jitter-ratio must be between 0 and 1"
                     (retry-policy-jitter-ratio-error-path condition)))))

(define-condition retry-policy-max-retries-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-max-retries-error-path))
  (:default-initargs :code :retry-policy-max-retries)
  (:documentation
   "The retry ceiling is negative, or not a safe integer.")
  (:report (lambda (condition stream)
             (format stream "~a.max-retries must be a non-negative safe integer"
                     (retry-policy-max-retries-error-path condition)))))

(define-condition retry-policy-codes-empty-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-codes-empty-error-path))
  (:default-initargs :code :retry-policy-codes-empty)
  (:documentation
   "A normal-mode policy declares no retryable code.

An empty list is not the same as declaring none, which takes the defaults; it is a
stated policy that can never retry.")
  (:report (lambda (condition stream)
             (format stream "~a.retryable-codes must not be empty"
                     (retry-policy-codes-empty-error-path condition)))))

(define-condition retry-policy-codes-not-strings-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-codes-not-strings-error-path))
  (:default-initargs :code :retry-policy-codes-not-strings)
  (:documentation
   "A declared retryable code is empty, or is not a string at all.

A code is matched against a provider's own code, so a non-string can never match
one.")
  (:report (lambda (condition stream)
             (format stream "~a.retryable-codes must contain only non-empty strings"
                     (retry-policy-codes-not-strings-error-path condition)))))

(define-condition retry-policy-codes-duplicate-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-codes-duplicate-error-path))
  (:default-initargs :code :retry-policy-codes-duplicate)
  (:documentation
   "A normal-mode policy declares one retryable code twice.

A duplicate changes nothing about the answer, which is why it is refused rather
than silently removed: the policy says something its author did not mean.")
  (:report (lambda (condition stream)
             (format stream "~a.retryable-codes must not contain duplicates"
                     (retry-policy-codes-duplicate-error-path condition)))))

(define-condition retry-policy-mode-error (llm-vocabulary-error)
  ((path :initarg :path :reader retry-policy-mode-error-path))
  (:default-initargs :code :retry-policy-mode)
  (:documentation
   "A policy names a mode that is neither normal nor always.

The diagnostic spells both tags as PRIN1 does, which is what a configuration
surface shows for a keyword.")
  (:report (lambda (condition stream)
             (format stream "~a.mode must be :NORMAL or :ALWAYS"
                     (retry-policy-mode-error-path condition)))))

;;; ---------------------------------------------------------------------------
;;; A message crossing the JSON boundary
;;; ---------------------------------------------------------------------------

(define-condition message-not-lossless-error (llm-vocabulary-error)
  ((message :initarg :message :reader message-not-lossless-error-message))
  (:default-initargs :code :message-not-lossless)
  (:documentation
   "A message cannot survive the JSON boundary every durable store imposes.

MESSAGE is the offending value, which the report prints; see MESSAGE.LISP's file
header for why the detaching copy stands in for `structuredClone'.")
  (:report (lambda (condition stream)
             (format stream "message is not losslessly JSON-serializable: ~s"
                     (message-not-lossless-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-condition llm-error-member-not-non-empty-string-error (llm-vocabulary-error)
  ((member :initarg :member :reader llm-error-member-not-non-empty-string-error-member))
  (:default-initargs :code :llm-error-member-not-non-empty-string)
  (:documentation
   "A fact LLM-ERROR was asked to carry is empty, or not a string at all.

One class for the three members because the sentence is one sentence with the
member's own name in it: MEMBER is `message', `code', or `requestId'.  This is not
an LLM-ERROR: the original's constructor refuses a malformed argument before there
is a failure to classify, so a bad code stays a programming error rather than
something a caller might route on.")
  (:report (lambda (condition stream)
             (format stream "LlmError ~a must be a non-empty string"
                     (llm-error-member-not-non-empty-string-error-member condition)))))

(define-condition llm-error-status-not-in-range-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :llm-error-status-not-in-range)
  (:documentation
   "An HTTP status LLM-ERROR was asked to carry is outside 100 through 599.

The refusal names no value because the whole sentence is the range itself.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "LlmError status must be an integer from 100 through 599"
                           stream))))

(define-condition llm-error-retry-after-not-positive-finite-error (llm-vocabulary-error)
  ()
  (:default-initargs :code :llm-error-retry-after-not-positive-finite)
  (:documentation
   "The provider retry hint LLM-ERROR was asked to carry is not a positive finite
number of milliseconds.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "LlmError providerRetryAfterMs must be a positive finite number"
                           stream))))

(define-condition adapter-stream-not-implemented-error (llm-vocabulary-error)
  ((adapter-class :initarg :adapter-class
                  :reader adapter-stream-not-implemented-error-adapter-class))
  (:default-initargs :code :adapter-stream-not-implemented)
  (:documentation
   "A backend's adapter class supplies no STREAM method.

ADAPTER-CLASS is the class name, already read off the instance.  The base method
signals, the way SAVE-TEXT does for a spill backend that implements nothing, so an
adapter that cannot stream says so rather than answering an empty chunk vector.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement STREAM"
                     (adapter-stream-not-implemented-error-adapter-class condition)))))

;;; ---------------------------------------------------------------------------
;;; The service boundary's recoverable failures (P4)
;;; ---------------------------------------------------------------------------

(define-condition llm-service-unavailable-error (llm-vocabulary-error)
  ((name :initarg :name :initform nil :reader llm-service-unavailable-error-name)
   (cause :initarg :cause :initform nil :reader llm-service-unavailable-error-cause))
  (:default-initargs :code :llm-service-unavailable)
  (:documentation
   "Resolving the LLM seam from a context failed for a reason other than absence.

The lookup is optional: a context that provides no LLM under either key answers
NIL and the caller reports NO_ADAPTER, which is a composition fact.  Anything
else — a context that is not a context, a broken provider chain — is a failure,
and it is reported as this class with CAUSE instead of being folded into the
`no adapter' answer.")
  (:report (lambda (condition stream)
             (let ((cause (llm-service-unavailable-error-cause condition)))
               (format stream "the LLM service~@[ ~s~] could not be resolved~@[: ~a~]"
                       (llm-service-unavailable-error-name condition)
                       cause)))))

(define-condition provider-request-failed (condition)
  ((provider :initarg :provider :initform nil :reader provider-request-failed-provider)
   (model :initarg :model :initform nil :reader provider-request-failed-model)
   (failure :initarg :failure :initform nil :reader provider-request-failed-failure)
   (cause :initarg :cause :initform nil :reader provider-request-failed-cause)
   (attempt :initarg :attempt :initform 0 :reader provider-request-failed-attempt))
  (:documentation
   "A model request failed at the adapter boundary.

Signalled from inside the `RESTART-CASE' %STREAM-WITH-REGISTRATION establishes,
before the failure is projected into the terminal `error' finish chunk.  It is a
plain CONDITION rather than an ERROR: with no handler the signal returns, the
chunk is produced, and the durable retry policy sees exactly the failure it saw
before.  A handler may invoke RETRY-MODEL-REQUEST to re-run the whole request
from the waterfall (safe even for a prepared call, because the retry starts a
fresh dispatch) or USE-FALLBACK-CHUNKS to substitute a chunk vector it owns.

FAILURE is the provider-neutral snapshot the finish chunk carries, so a handler
reads the provider's status and code without re-deriving them; CAUSE is the
original condition.  ATTEMPT counts the retries already taken for this request
from its top of the waterfall, zero on the first failure, so a host policy can
bound RETRY-MODEL-REQUEST without keeping its own per-request state.")
  (:report (lambda (condition stream)
             (format stream "model request for provider ~s blocked: ~a"
                     (provider-request-failed-provider condition)
                     (or (getf (provider-request-failed-failure condition) :message)
                         (provider-request-failed-cause condition))))))
