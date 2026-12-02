;;;; errors.lisp --- the refusals the session module authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; packages/core/session/src.  The original throws an undifferentiated `Error'
;;;; at every one of them, so the only thing a caller can match is the wording.
;;;; Each refusal therefore gets a condition class here, the collection
;;;; CORDIS already performed for property access and CORE/AGENT-LOOP for its
;;;; own loop, and the reports reproduce that wording exactly: the text is what a
;;;; surface renders and what every test in this module matches with `search'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SESSION-ERROR-CODE is the
;;;;     programmatic tag, on the pattern HARNESS.ERROR.CODE and
;;;;     AGENT-LOOP-ERROR-CODE already set; no caller parses a report.
;;;;   A report is derived from the condition's own slots
;;;;     Most refusals name a value the caller needs — a field, an index, a
;;;;     sequence number, a session id — so that value is a slot and the report
;;;;     is computed from it, which is SESSION-PERSISTENCE's reading: one place a
;;;;     message can be wrong instead of two.  A refusal whose wording is fixed
;;;;     states the text in the report and takes no slots.
;;;;   The two count refusals of one field are one class
;;;;     `SessionSeq()' and `SessionLogOffset()' refuse the same value the same
;;;;     way; the only thing that tells them apart is the role named in the
;;;;     message, so it is a slot.
;;;;   A wrapped failure is a slot, not a string
;;;;     `seed-event-invalid-error' re-states an underlying condition — the fold
;;;;     refusal that rejected a seed event — and the original interpolates it
;;;;     with `String(cause)'.  It is kept as a condition here, because a caller
;;;;     that wants more than the report walks the cause; a refusal whose wording
;;;;     is fixed, such as a re-entered append, needs no such slot.

(in-package #:eikonal.harness.native.session)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition session-error (error)
  ((code :initarg :code :reader session-error-code))
  (:documentation
   "Base for every refusal this module authors itself.

CODE is the stable machine-readable tag — `:session-header-version',
`:source-seqs-not-array' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders what
it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (session-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Log positions
;;; ---------------------------------------------------------------------------

(define-condition invalid-log-position-error (session-error)
  ((role :initarg :role :reader invalid-log-position-error-role)
   (value :initarg :value :reader invalid-log-position-error-value))
  (:default-initargs :code :invalid-log-position)
  (:documentation
   "A claimed log position is not a non-negative safe integer.

One class for both spellings because it is one admission: `SessionSeq()' and
`SessionLogOffset()' enforce the same rule over the same value, and ROLE names
which one refused.")
  (:report (lambda (condition stream)
             (format stream "~a must be a non-negative safe integer, got ~s"
                     (invalid-log-position-error-role condition)
                     (invalid-log-position-error-value condition)))))

;;; ---------------------------------------------------------------------------
;;; Stored source-sequence ranges
;;; ---------------------------------------------------------------------------

(define-condition seq-ranges-not-array-error (session-error)
  ()
  (:default-initargs :code :source-seqs-not-array)
  (:documentation
   "A stored source-sequence value is not an array.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs must be an array" stream))))

(define-condition seq-ranges-not-safe-integers-error (session-error)
  ()
  (:default-initargs :code :source-seqs-not-safe-integers)
  (:documentation
   "A stored source-sequence entry does not spell a position.

A fraction, an infinity, a NaN, and a count past the safe-integer bound all reach
a JavaScript reader as something other than what the writer meant.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs must contain non-negative safe integers"
                           stream))))

(define-condition seq-ranges-exceeds-limit-error (session-error)
  ()
  (:default-initargs :code :source-seqs-exceed-limit)
  (:documentation
   "A stored source list names more entries than the owning event permits.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs exceeds its event sequence" stream))))

(define-condition seq-ranges-reversed-error (session-error)
  ()
  (:default-initargs :code :source-seqs-reversed-range)
  (:documentation
   "A stored `[start, end]' pair runs backwards.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs ranges require start <= end" stream))))

(define-condition seq-ranges-range-exceeds-limit-error (session-error)
  ()
  (:default-initargs :code :source-seqs-range-exceed-limit)
  (:documentation
   "A stored pair would expand to more entries than the owning event permits.

The bound is checked before the pair is expanded, because a two-element pair can
name more events than the event it belongs to has.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs range exceeds its event sequence" stream))))

(define-condition seq-ranges-malformed-entry-error (session-error)
  ()
  (:default-initargs :code :source-seqs-malformed-range)
  (:documentation
   "A stored entry is neither a bare number nor a two-element range.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs range entries must be [start, end] pairs"
                           stream))))

(define-condition seq-ranges-not-increasing-error (session-error)
  ()
  (:default-initargs :code :source-seqs-not-increasing)
  (:documentation
   "Expanded ranges and bare entries together are not strictly increasing.

A sequence that is not strictly increasing is not a source list a session log can
contain; the writer stores one verbatim and this reader is where the rule lands.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs ranges must be strictly increasing" stream))))

;;; ---------------------------------------------------------------------------
;;; The storage header
;;; ---------------------------------------------------------------------------

(define-condition session-header-not-record-error (session-error)
  ()
  (:default-initargs :code :session-header-not-record)
  (:documentation
   "A creation or restored header is not a plain JSON record.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header is not a plain JSON record" stream))))

(define-condition session-header-unknown-field-error (session-error)
  ()
  (:default-initargs :code :session-header-unknown-field)
  (:documentation
   "A header states a field this reader does not know.

`seed-length' is named because it is the one field a log from another build was
observed to carry and this one refuses outright.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header has invalid field \"seed-length\"" stream))))

(define-condition session-header-version-error (session-error)
  ((expected :initarg :expected :reader session-header-version-error-expected)
   (actual :initarg :actual :reader session-header-version-error-actual))
  (:default-initargs :code :session-header-version)
  (:documentation
   "The header's format version is not the one this build writes.")
  (:report (lambda (condition stream)
             (format stream "session header version must be ~d, got ~s"
                     (session-header-version-error-expected condition)
                     (session-header-version-error-actual condition)))))

(define-condition session-header-id-error (session-error)
  ((actual :initarg :actual :reader session-header-id-error-actual)
   (expected :initarg :expected :reader session-header-id-error-expected))
  (:default-initargs :code :session-header-id)
  (:documentation
   "The header's id does not mirror the session identity it belongs to.")
  (:report (lambda (condition stream)
             (format stream "session header id ~s does not match session id ~s"
                     (session-header-id-error-actual condition)
                     (session-header-id-error-expected condition)))))

(define-condition session-header-created-at-error (session-error)
  ()
  (:default-initargs :code :session-header-created-at)
  (:documentation
   "The header's creation time is not a non-negative safe integer.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header createdAt must be a non-negative safe integer"
                           stream))))

(define-condition session-header-cwd-type-error (session-error)
  ()
  (:default-initargs :code :session-header-cwd-type)
  (:documentation
   "The header's stated cwd is not a string.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header cwd must be a string" stream))))

(define-condition session-header-cwd-path-error (session-error)
  ((value :initarg :value :reader session-header-cwd-path-error-value))
  (:default-initargs :code :session-header-cwd-path)
  (:documentation
   "The header's stated cwd is not an absolute path.")
  (:report (lambda (condition stream)
             (format stream "session header cwd must be an absolute path, got ~s"
                     (session-header-cwd-path-error-value condition)))))

(define-condition session-header-parent-session-error (session-error)
  ()
  (:default-initargs :code :session-header-parent-session)
  (:documentation
   "The header's stated parent session is not a string.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header parentSession must be a string" stream))))

(define-condition session-header-is-seeded-error (session-error)
  ()
  (:default-initargs :code :session-header-is-seeded)
  (:documentation
   "The header's `isSeeded' field is not a stated JSON boolean.

Stated AND holding T or NIL, because JSON null is the symbol NULL and absence is
absence; the three must not collapse into each other, since this is the one field
a resume keys off.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header isSeeded must be a boolean" stream))))

(define-condition session-header-origin-error (session-error)
  ()
  (:default-initargs :code :session-header-origin)
  (:documentation
   "The header's stated origin is not the one delegated child spelling.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header origin must be \"subagent\"" stream))))

(define-condition session-header-delegation-depth-error (session-error)
  ()
  (:default-initargs :code :session-header-delegation-depth)
  (:documentation
   "The header's stated delegation depth is not a non-negative safe integer.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header delegationDepth must be a non-negative safe integer"
                           stream))))

(define-condition session-header-agent-preset-error (session-error)
  ()
  (:default-initargs :code :session-header-agent-preset)
  (:documentation
   "The header's stated agent preset is not a string.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header agentPreset must be a string" stream))))

(define-condition session-header-not-serializable-error (session-error)
  ()
  (:default-initargs :code :session-header-not-serializable)
  (:documentation
   "A header holds a value with no lossless JSON spelling, so it cannot be stored.

A function, a symbol, an infinity, and anything else the durable form cannot carry
reach here through the snapshot that detaches the caller's header.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session header is not losslessly JSON-serializable" stream))))

;;; ---------------------------------------------------------------------------
;;; Message shape
;;; ---------------------------------------------------------------------------
;;; Every report names SUBJECT, the locator the caller built — `session event at
;;; seq 3', `seed "user/message" at index 1' — because the same nine refusals
;;; serve both the append boundary and the seed boundary.

(define-condition message-missing-id-error (session-error)
  ((subject :initarg :subject :reader message-missing-id-error-subject))
  (:default-initargs :code :message-missing-id)
  (:documentation
   "A message-producing event lacks a message with a non-empty identity.")
  (:report (lambda (condition stream)
             (format stream "~a lacks an identified message"
                     (message-missing-id-error-subject condition)))))

(define-condition message-role-error (session-error)
  ((subject :initarg :subject :reader message-role-error-subject)
   (role :initarg :role :reader message-role-error-role))
  (:default-initargs :code :message-role)
  (:documentation
   "A message's role is not the one its event type requires.

ROLE is the required role already rendered as the original renders it, because the
role is derived from the event type rather than carried by the event.")
  (:report (lambda (condition stream)
             (format stream "~a message must have role ~a"
                     (message-role-error-subject condition)
                     (message-role-error-role condition)))))

(define-condition message-source-error (session-error)
  ((subject :initarg :subject :reader message-source-error-subject))
  (:default-initargs :code :message-source)
  (:documentation
   "A message's source is not an identified record.")
  (:report (lambda (condition stream)
             (format stream "~a message has invalid source"
                     (message-source-error-subject condition)))))

(define-condition message-content-error (session-error)
  ((subject :initarg :subject :reader message-content-error-subject))
  (:default-initargs :code :message-content)
  (:documentation
   "A message's content is not an array, which is what a JSON content list is.")
  (:report (lambda (condition stream)
             (format stream "~a message has invalid content"
                     (message-content-error-subject condition)))))

(define-condition message-plugin-source-error (session-error)
  ((subject :initarg :subject :reader message-plugin-source-error-subject))
  (:default-initargs :code :message-plugin-source)
  (:documentation
   "A `system/message' is not attributed to a named plugin.")
  (:report (lambda (condition stream)
             (format stream "~a message must have plugin source"
                     (message-plugin-source-error-subject condition)))))

(define-condition message-model-source-error (session-error)
  ((subject :initarg :subject :reader message-model-source-error-subject))
  (:default-initargs :code :message-model-source)
  (:documentation
   "An `assistant/message' is not attributed to a provider and model.")
  (:report (lambda (condition stream)
             (format stream "~a message must have model source"
                     (message-model-source-error-subject condition)))))

(define-condition message-tool-source-error (session-error)
  ((subject :initarg :subject :reader message-tool-source-error-subject))
  (:default-initargs :code :message-tool-source)
  (:documentation
   "A `tool/result' does not name the call it answers.")
  (:report (lambda (condition stream)
             (format stream "~a message must have tool source"
                     (message-tool-source-error-subject condition)))))

(define-condition message-tool-result-block-error (session-error)
  ((subject :initarg :subject :reader message-tool-result-block-error-subject))
  (:default-initargs :code :message-tool-result-block)
  (:documentation
   "A `tool/result' carries something other than exactly one tool-result block.")
  (:report (lambda (condition stream)
             (format stream "~a message must contain one tool-result block"
                     (message-tool-result-block-error-subject condition)))))

(define-condition message-tool-call-id-error (session-error)
  ((subject :initarg :subject :reader message-tool-call-id-error-subject))
  (:default-initargs :code :message-tool-call-id)
  (:documentation
   "A `tool/result' block names a different call from the one its source states.")
  (:report (lambda (condition stream)
             (format stream "~a message has mismatched tool call ids"
                     (message-tool-call-id-error-subject condition)))))

;;; ---------------------------------------------------------------------------
;;; The seed boundary, from the fixed envelope
;;; ---------------------------------------------------------------------------

(define-condition seed-settlement-fields-error (session-error)
  ((type :initarg :type :reader seed-settlement-fields-error-type)
   (index :initarg :index :reader seed-settlement-fields-error-index))
  (:default-initargs :code :seed-settlement-fields)
  (:documentation
   "A restored assistant settlement does not name its turn and step, or carries no
stream array.

TYPE is the event type already rendered, because the locator names it the way a
log on disk does.")
  (:report (lambda (condition stream)
             (format stream "seed ~a at index ~d has invalid settlement fields"
                     (seed-settlement-fields-error-type condition)
                     (seed-settlement-fields-error-index condition)))))

(define-condition seed-adapter-defaults-error (session-error)
  ((index :initarg :index :reader seed-adapter-defaults-error-index))
  (:default-initargs :code :seed-adapter-defaults)
  (:documentation
   "An imported adapter-default marker is malformed or claims a provenance the
config does not state.")
  (:report (lambda (condition stream)
             (format stream "seed request/header at index ~d has invalid adapterDefaults"
                     (seed-adapter-defaults-error-index condition)))))

(define-condition seed-provider-model-error (session-error)
  ((index :initarg :index :reader seed-provider-model-error-index))
  (:default-initargs :code :seed-provider-model)
  (:documentation
   "An imported request header names no complete provider and model route.")
  (:report (lambda (condition stream)
             (format stream "seed request/header at index ~d lacks provider/model"
                     (seed-provider-model-error-index condition)))))

(define-condition seed-reasoning-effort-error (session-error)
  ((index :initarg :index :reader seed-reasoning-effort-error-index))
  (:default-initargs :code :seed-reasoning-effort)
  (:documentation
   "An imported request header states a reasoning effort that is not a non-empty
string.")
  (:report (lambda (condition stream)
             (format stream "seed request/header at index ~d has an invalid reasoningEffort"
                     (seed-reasoning-effort-error-index condition)))))

(define-condition seed-reason-error (session-error)
  ((index :initarg :index :reader seed-reason-error-index))
  (:default-initargs :code :seed-reason)
  (:documentation
   "An imported request header does not state one of the four header reasons.")
  (:report (lambda (condition stream)
             (format stream "seed request/header at index ~d has an invalid reason"
                     (seed-reason-error-index condition)))))

(define-condition seed-starts-series-error (session-error)
  ((index :initarg :index :reader seed-starts-series-error-index))
  (:default-initargs :code :seed-starts-series)
  (:documentation
   "An imported starts-series marker is stated as something other than T.")
  (:report (lambda (condition stream)
             (format stream "seed request/header at index ~d has an invalid startsSeries marker"
                     (seed-starts-series-error-index condition)))))

(define-condition seed-envelope-error (session-error)
  ((index :initarg :index :reader seed-envelope-error-index))
  (:default-initargs :code :seed-envelope)
  (:documentation
   "A seed event is not the fixed envelope: an unknown own key, a missing `data',
or a field of the wrong type.

One class for the three sites because it is one refusal: the original tests the
whole envelope in one conjunction and throws the same text from each branch.")
  (:report (lambda (condition stream)
             (format stream "seed event at index ~d has an invalid event envelope"
                     (seed-envelope-error-index condition)))))

(define-condition session-event-not-serializable-error (session-error)
  ()
  (:default-initargs :code :session-event-not-serializable)
  (:documentation
   "A borrowed event has no lossless JSON copy, so it cannot be adopted.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session event is not losslessly JSON-serializable" stream))))

;;; ---------------------------------------------------------------------------
;;; Constructing one session from a seed
;;; ---------------------------------------------------------------------------

(define-condition seed-event-serialization-error (session-error)
  ((index :initarg :index :reader seed-event-serialization-error-index))
  (:default-initargs :code :seed-event-serialization)
  (:documentation
   "A borrowed seed event has no lossless JSON copy, so it cannot be detached.")
  (:report (lambda (condition stream)
             (format stream "seed event at index ~d is not losslessly JSON-serializable"
                     (seed-event-serialization-error-index condition)))))

(define-condition seed-contiguity-error (session-error)
  ((index :initarg :index :reader seed-contiguity-error-index)
   (actual :initarg :actual :reader seed-contiguity-error-actual)
   (expected :initarg :expected :reader seed-contiguity-error-expected))
  (:default-initargs :code :seed-contiguity)
  (:documentation
   "A seed event's sequence number is not the position it occupies in the seed.

ACTUAL is the sequence already rendered the way a template literal renders one,
because a seed may state a position this build cannot read as a number at all.")
  (:report (lambda (condition stream)
             (format stream "seed event at index ~d has seq ~a (expected ~d); seed must be contiguous from 0"
                     (seed-contiguity-error-index condition)
                     (seed-contiguity-error-actual condition)
                     (seed-contiguity-error-expected condition)))))

(define-condition seed-event-invalid-error (session-error)
  ((index :initarg :index :reader seed-event-invalid-error-index)
   (cause :initarg :cause :reader seed-event-invalid-error-cause))
  (:default-initargs :code :seed-event-invalid)
  (:documentation
   "A seed event failed the surface fold that would admit it.

CAUSE is the fold's own refusal, kept as a condition because that is where the
detail lives: the report states which position and what failed, and a caller that
wants more walks the cause.")
  (:report (lambda (condition stream)
             (format stream "invalid seed event at index ~d: ~a"
                     (seed-event-invalid-error-index condition)
                     (seed-event-invalid-error-cause condition)))))

(define-condition seeded-without-seed-error (session-error)
  ()
  (:default-initargs :code :seeded-without-seed)
  (:documentation
   "A seeded header was supplied with no constructor seed to fill its prefix.
The remedy is a caller's to make, not a retry's.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "seeded session requires an explicit constructor seed" stream))))

(define-condition seeded-without-inherited-count-error (session-error)
  ()
  (:default-initargs :code :seeded-without-inherited-count)
  (:documentation
   "A seeded header was supplied with no fork-inherited prefix length.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "seeded session requires an inherited event count" stream))))

(define-condition unseeded-inherited-count-error (session-error)
  ()
  (:default-initargs :code :unseeded-inherited-count)
  (:documentation
   "An unseeded session was given a nonzero inherited prefix length.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "unseeded session inherited event count must be 0" stream))))

(define-condition inherited-count-exceeds-log-error (session-error)
  ()
  (:default-initargs :code :inherited-count-exceeds-log)
  (:documentation
   "The inherited prefix length is longer than the event log itself.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session inherited event count exceeds its event log" stream))))

(define-condition seed-prefix-mismatch-error (session-error)
  ()
  (:default-initargs :code :seed-prefix-mismatch)
  (:documentation
   "A fresh seeded child's constructor seed is not as long as the prefix the header
says it inherited.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "seeded session constructor seed must equal its inherited prefix"
                           stream))))

(define-condition event-payload-not-serializable-error (session-error)
  ((type :initarg :type :reader event-payload-not-serializable-error-type)
   (part :initarg :part :reader event-payload-not-serializable-error-part))
  (:default-initargs :code :event-payload-not-serializable)
  (:documentation
   "An appended event's payload or surface metadata has no lossless JSON copy.

TYPE is the event type already rendered; PART names which of the two halves failed,
because the two refusals differ only there.")
  (:report (lambda (condition stream)
             (format stream "session event ~a carries non-JSON-serializable ~a"
                     (event-payload-not-serializable-error-type condition)
                     (event-payload-not-serializable-error-part condition)))))

(define-condition session-not-published-error (session-error)
  ((id :initarg :id :reader session-not-published-error-id))
  (:default-initargs :code :session-not-published)
  (:documentation
   "A Store-owned session was written before its `session/created' dispatch
completed.

Publication is the boundary: a creation listener runs while the entry exists but
is not yet published, and an append there would enter the log before every other
listener has seen the session.")
  (:report (lambda (condition stream)
             (format stream "session ~s cannot be appended before it is published"
                     (session-not-published-error-id condition)))))

(define-condition append-reentered-error (session-error)
  ()
  (:default-initargs :code :append-reentered)
  (:documentation
   "An append was started while another append of the same session was still being
published, which would let two events interleave in the log.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "session append cannot reenter while another append is being published"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; Event payload validation
;;; ---------------------------------------------------------------------------

(define-condition event-data-not-record-error (session-error)
  ((subject :initarg :subject :reader event-data-not-record-error-subject))
  (:default-initargs :code :event-data-not-record)
  (:documentation
   "A checked event's payload is not a JSON record.")
  (:report (lambda (condition stream)
             (format stream "~a data must be an object"
                     (event-data-not-record-error-subject condition)))))

(define-condition event-header-not-record-error (session-error)
  ((subject :initarg :subject :reader event-header-not-record-error-subject))
  (:default-initargs :code :event-header-not-record)
  (:documentation
   "A request-header event's `header' field is not a JSON record.")
  (:report (lambda (condition stream)
             (format stream "~a header must be an object"
                     (event-header-not-record-error-subject condition)))))

(define-condition header-system-present-error (session-error)
  ((subject :initarg :subject :reader header-system-present-error-subject))
  (:default-initargs :code :header-system-present)
  (:documentation
   "A request header states `system', which belongs to a `system/message' event.

Two spellings of one request would make two headers that mean the same thing
compare differently.")
  (:report (lambda (condition stream)
             (format stream "~a must omit header.system; use system/message"
                     (header-system-present-error-subject condition)))))

(define-condition header-empty-tools-error (session-error)
  ((subject :initarg :subject :reader header-empty-tools-error-subject))
  (:default-initargs :code :header-empty-tools)
  (:documentation
   "A request header states an empty tool list rather than omitting it.")
  (:report (lambda (condition stream)
             (format stream "~a must omit empty tools"
                     (header-empty-tools-error-subject condition)))))

(define-condition header-empty-adapter-defaults-error (session-error)
  ((subject :initarg :subject :reader header-empty-adapter-defaults-error-subject))
  (:default-initargs :code :header-empty-adapter-defaults)
  (:documentation
   "A request header states an adapter-default record that marks nothing.")
  (:report (lambda (condition stream)
             (format stream "~a must omit empty adapterDefaults"
                     (header-empty-adapter-defaults-error-subject condition)))))

(define-condition tool-result-error-block-error (session-error)
  ((subject :initarg :subject :reader tool-result-error-block-error-subject))
  (:default-initargs :code :tool-result-error-block)
  (:documentation
   "A `tool/result' states `error' but its first content block does not mark the
failure, so the event would read as a success.")
  (:report (lambda (condition stream)
             (format stream "~a error requires message content[0] with :is-error t"
                     (tool-result-error-block-error-subject condition)))))

;;; ---------------------------------------------------------------------------
;;; Surface metadata
;;; ---------------------------------------------------------------------------

(define-condition surface-not-eligible-error (session-error)
  ((type :initarg :type :reader surface-not-eligible-error-type)
   (marker :initarg :marker :reader surface-not-eligible-error-marker))
  (:default-initargs :code :surface-not-eligible)
  (:documentation
   "An event type that produces no message carries one of the surface markers.

TYPE is the event type already rendered; MARKER names which of the two markers was
stated, because the two refusals differ only there.")
  (:report (lambda (condition stream)
             (format stream "session event ~a is not surface-eligible and cannot carry ~a"
                     (surface-not-eligible-error-type condition)
                     (surface-not-eligible-error-marker condition)))))

(define-condition surface-marker-missing-error (session-error)
  ((type :initarg :type :reader surface-marker-missing-error-type))
  (:default-initargs :code :surface-marker-missing)
  (:documentation
   "A message-producing event carries no surface marker, so it never entered the
surface and would silently vanish from every derived history.")
  (:report (lambda (condition stream)
             (format stream "session event ~a is surface-eligible and requires a surfaceOp marker"
                     (surface-marker-missing-error-type condition)))))

(define-condition surface-op-replace-invalid-error (session-error)
  ((type :initarg :type :reader surface-op-replace-invalid-error-type))
  (:default-initargs :code :surface-op-replace-invalid)
  (:documentation
   "A replacement marker is a record but not the exact positional-replacement
shape.")
  (:report (lambda (condition stream)
             (format stream "session event ~a carries an invalid replace surfaceOp"
                     (surface-op-replace-invalid-error-type condition)))))

(define-condition surface-op-invalid-error (session-error)
  ((type :initarg :type :reader surface-op-invalid-error-type))
  (:default-initargs :code :surface-op-invalid)
  (:documentation
   "A surface marker is neither `:append' nor a replacement record.")
  (:report (lambda (condition stream)
             (format stream "session event ~a carries an invalid surfaceOp"
                     (surface-op-invalid-error-type condition)))))

(define-condition assistant-message-source-stream-error (session-error)
  ()
  (:default-initargs :code :assistant-message-source-stream)
  (:documentation
   "An `assistant/message' cites earlier events, which duplicates the source stream
it already embeds.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "assistant/message embeds its source stream and cannot carry sourceEventSeqs"
                           stream))))

(define-condition source-seqs-not-array-error (session-error)
  ((seq :initarg :seq :reader source-seqs-not-array-error-seq))
  (:default-initargs :code :source-seqs-not-array-on-event)
  (:documentation
   "An event states `sourceEventSeqs' as something other than an array.")
  (:report (lambda (condition stream)
             (format stream "sourceEventSeqs on event at seq ~d must be an array when present"
                     (source-seqs-not-array-error-seq condition)))))

(define-condition source-seqs-empty-error (session-error)
  ()
  (:default-initargs :code :source-seqs-empty)
  (:documentation
   "An event states an empty `sourceEventSeqs', which cites nothing.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs must not be empty" stream))))

(define-condition source-seqs-not-safe-integers-error (session-error)
  ((type :initarg :type :reader source-seqs-not-safe-integers-error-type))
  (:default-initargs :code :source-seqs-not-safe-integers-on-event)
  (:documentation
   "A citation is not a densely stated non-negative safe integer position.")
  (:report (lambda (condition stream)
             (format stream "session event ~a sourceEventSeqs must densely contain non-negative safe integers"
                     (source-seqs-not-safe-integers-error-type condition)))))

(define-condition source-seqs-duplicate-error (session-error)
  ()
  (:default-initargs :code :source-seqs-duplicate)
  (:documentation
   "A citation list names the same event twice.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "sourceEventSeqs must not contain duplicates" stream))))

(define-condition source-seqs-not-earlier-error (session-error)
  ((source :initarg :source :reader source-seqs-not-earlier-error-source)
   (seq :initarg :seq :reader source-seqs-not-earlier-error-seq))
  (:default-initargs :code :source-seqs-not-earlier)
  (:documentation
   "An event cites a position at or after its own, which no reader could follow.")
  (:report (lambda (condition stream)
             (format stream "sourceEventSeqs must reference earlier events: ~d >= current seq ~d"
                     (source-seqs-not-earlier-error-source condition)
                     (source-seqs-not-earlier-error-seq condition)))))

(define-condition source-seqs-missing-shadowed-error (session-error)
  ((missing :initarg :missing :reader source-seqs-missing-shadowed-error-missing))
  (:default-initargs :code :source-seqs-missing-shadowed)
  (:documentation
   "A replacement does not cite every surface node it shadows, so a replay could
not tell what it derived from.

MISSING is the list of un-cited node positions, in surface order.")
  (:report (lambda (condition stream)
             (format stream "surface replace: sourceEventSeqs must include every shadowed surface node; missing ~{~d~^, ~}"
                     (source-seqs-missing-shadowed-error-missing condition)))))

;;; ---------------------------------------------------------------------------
;;; The surface fold
;;; ---------------------------------------------------------------------------

(define-condition replace-bounds-not-earlier-error (session-error)
  ((seq :initarg :seq :reader replace-bounds-not-earlier-error-seq))
  (:default-initargs :code :replace-bounds-not-earlier)
  (:documentation
   "A replacement names a range that reaches to or past the replacing event.")
  (:report (lambda (condition stream)
             (format stream "surface replace at seq ~d: startSeq and endSeq must reference earlier events"
                     (replace-bounds-not-earlier-error-seq condition)))))

(define-condition replace-seq-not-found-error (session-error)
  ((which :initarg :which :reader replace-seq-not-found-error-which)
   (seq :initarg :seq :reader replace-seq-not-found-error-seq))
  (:default-initargs :code :replace-seq-not-found)
  (:documentation
   "A replacement names an end that is not on the current surface.

WHICH is `start' or `end', because the two refusals differ only there.")
  (:report (lambda (condition stream)
             (format stream "surface replace: ~a seq ~d not found in surface"
                     (replace-seq-not-found-error-which condition)
                     (replace-seq-not-found-error-seq condition)))))

(define-condition replace-range-reversed-error (session-error)
  ((start :initarg :start :reader replace-range-reversed-error-start)
   (start-index :initarg :start-index :reader replace-range-reversed-error-start-index)
   (end :initarg :end :reader replace-range-reversed-error-end)
   (end-index :initarg :end-index :reader replace-range-reversed-error-end-index))
  (:default-initargs :code :replace-range-reversed)
  (:documentation
   "A replacement's declared start lies after its declared end on the surface.
The indices are carried beside the positions, as the original renders both.")
  (:report (lambda (condition stream)
             (format stream "surface replace: start seq ~d (index ~d) is after end seq ~d (index ~d)"
                     (replace-range-reversed-error-start condition)
                     (replace-range-reversed-error-start-index condition)
                     (replace-range-reversed-error-end condition)
                     (replace-range-reversed-error-end-index condition)))))

(define-condition tool-rewrite-arity-error (session-error)
  ()
  (:default-initargs :code :tool-rewrite-arity)
  (:documentation
   "A `tool/result' replacement does not shadow exactly one current node.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool/result surface replacement must rewrite exactly one current node"
                           stream))))

(define-condition tool-rewrite-target-error (session-error)
  ()
  (:default-initargs :code :tool-rewrite-target)
  (:documentation
   "A `tool/result' replacement targets a node that is not a current `tool/result'.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool/result surface replacement must target a current tool/result"
                           stream))))

(define-condition tool-rewrite-content-error (session-error)
  ()
  (:default-initargs :code :tool-rewrite-content)
  (:documentation
   "A `tool/result' replacement changes more than the content block, so two events
claim to be the same call and disagree about which one it was.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "tool/result surface replacement may change only content"
                           stream))))

(define-condition system-head-rewrite-error (session-error)
  ()
  (:default-initargs :code :system-head-rewrite)
  (:documentation
   "A replacement covers surface node 0 while that node is the system prompt, which
only a `system/message' over exactly that node may rewrite.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "surface replace: node 0 holds the system prompt and may be rewritten only by a system/message over exactly that node"
                           stream))))

(define-condition event-seq-not-contiguous-error (session-error)
  ((actual :initarg :actual :reader event-seq-not-contiguous-error-actual)
   (expected :initarg :expected :reader event-seq-not-contiguous-error-expected))
  (:default-initargs :code :event-seq-not-contiguous)
  (:documentation
   "An event reached the fold at a position other than the one the fold expected,
so the log would have a hole.")
  (:report (lambda (condition stream)
             (format stream "session event seq ~d is not contiguous; expected ~d"
                     (event-seq-not-contiguous-error-actual condition)
                     (event-seq-not-contiguous-error-expected condition)))))

(define-condition projection-required-error (session-error)
  ((type :initarg :type :reader projection-required-error-type))
  (:default-initargs :code :projection-required)
  (:documentation
   "A plugin-owned message-producing event reached the fold with no interpreter
registered, so its message change would go unapplied.")
  (:report (lambda (condition stream)
             (format stream "session event ~a requires a message projection; load its owning plugin or supply its projection definition"
                     (projection-required-error-type condition)))))

(define-condition projection-removed-error (session-error)
  ((type :initarg :type :reader projection-removed-error-type))
  (:default-initargs :code :projection-removed)
  (:documentation
   "A read needs an interpreter that was removed while it was caching messages the
interpreter had produced, so the cache cannot be trusted.")
  (:report (lambda (condition stream)
             (format stream "session message projection ~a was removed or replaced; restore the session with its owning plugin"
                     (projection-removed-error-type condition)))))

;;; ---------------------------------------------------------------------------
;;; The store
;;; ---------------------------------------------------------------------------

(define-condition session-not-live-error (session-error)
  ((id :initarg :id :reader session-not-live-error-id))
  (:default-initargs :code :session-not-live)
  (:documentation
   "The session is not one this store entered and still holds, so it has no
publication carrier and no disposal edge.

A detached or prepared object rejects; only a session with a live store entry
can be announced, flushed, or detached.")
  (:report (lambda (condition stream)
             (format stream "session ~s is not live in this store"
                     (session-not-live-error-id condition)))))

(define-condition session-exists-error (session-error)
  ((id :initarg :id :reader session-exists-error-id))
  (:default-initargs :code :session-exists)
  (:documentation
   "A session with this id is already live in the store.

The id is re-checked at ENTER as well as at PREPARE, because the two are separate
public primitives and a caller may interleave arbitrary work between them.")
  (:report (lambda (condition stream)
             (format stream "session ~s already exists"
                     (session-exists-error-id condition)))))

(define-condition session-attached-error (session-error)
  ((id :initarg :id :reader session-attached-error-id))
  (:default-initargs :code :session-attached)
  (:documentation
   "The exact session object already belongs to some store's live table.")
  (:report (lambda (condition stream)
             (format stream "session ~s is already attached to a store"
                     (session-attached-error-id condition)))))

(define-condition session-announced-error (session-error)
  ((id :initarg :id :reader session-announced-error-id))
  (:default-initargs :code :session-announced)
  (:documentation
   "`session/created' has already been emitted for this entry, or its emission is
under way — including a reentrant call from a creation listener.")
  (:report (lambda (condition stream)
             (format stream "session ~s was already announced"
                     (session-announced-error-id condition)))))

(define-condition projection-registered-error (session-error)
  ((type :initarg :type :reader projection-registered-error-type))
  (:default-initargs :code :projection-registered)
  (:documentation
   "Another definition already interprets this event type, and two would make the
fold depend on registration order.")
  (:report (lambda (condition stream)
             (format stream "session message projection ~a is already registered"
                     (projection-registered-error-type condition)))))
