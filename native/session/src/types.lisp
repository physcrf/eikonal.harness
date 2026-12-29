;;;; types.lisp --- log positions, the event envelope, and the session header
;;;;
;;;; Port of packages/core/session/src/types.ts.
;;;;
;;;; Upstream this file is almost entirely types, and a TypeScript interface has
;;;; no runtime presence.  What survives is the vocabulary of keys, written out
;;;; once here, plus the two validators the brands carried.
;;;;
;;;;   event    (:type :user/message :seq 3 :time 1699999999999
;;;;             :data DATA
;;;;             [:surface-op :append | (:op :replace :start-seq 4 :end-seq 7)]
;;;;             [:source-event-seqs #(0 1)]
;;;;             [:ignorable t])
;;;;   data     per event type; see the EVENT TYPES table below
;;;;   header   (:version 3 :id "session-1" :created-at 1699999999999
;;;;             :is-seeded nil
;;;;             [:cwd "/work"] [:parent-session "session-0"]
;;;;             [:origin :subagent] [:delegation-depth 1]
;;;;             [:agent-preset "preset"])
;;;;   reason   (:kind :completed)  (:kind :blocked)  (:kind :max-tokens)
;;;;            (:kind :interrupted)
;;;;            (:kind :aborted :reason (:kind :user))
;;;;            (:kind :aborted :reason (:kind :hook :reason "…"))
;;;;            (:kind :error :error FAILURE)
;;;;   cancel   (:kind :user) (:kind :parent) (:kind :hook :reason "…")
;;;;            (:kind :disposed) (:kind :legacy)
;;;;
;;;; The event types this build knows, with the data each carries.  A type not
;;;; listed here is a plugin's own and reaches the log unchanged.
;;;;   :turn/start       (:turn 1)
;;;;   :turn/end         (:turn 1 :reason REASON)
;;;;   :step/start       (:turn 1 :step 1)
;;;;   :step/end         (:turn 1 :step 1)
;;;;   :user/message     MESSAGE
;;;;   :system/message   (:turn 1 :step 1 :message MESSAGE)
;;;;   :assistant/message (:turn 1 :step 1 :message MESSAGE :stream STREAM
;;;;                       [:usage USAGE] [:interrupted t])
;;;;   :assistant/attempt (:turn 1 :step 1 :stream STREAM)
;;;;   :tool/call        (:turn 1 :step 1 :call-id "c1" :name "read"
;;;;                       :arguments "{}")
;;;;   :tool/result      (:turn 1 :step 1 :message MESSAGE [:error FAILURE]
;;;;                       [:meta JSON])
;;;;   :request/header   (:header HEADER :reason :initial [:starts-series t])
;;;;   :request/context  (:provider "p" :model "m" [:context-window 128000]
;;;;                       [:system-prompt-update :in-history])
;;;;   :session/end-seed ([:inherited t])
;;;; A MESSAGE is EIKONAL.HARNESS.LLM.LLM's plist; its shape is written out in that
;;;; package's TYPES.LISP.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The tags are keywords
;;;;     Every closed-union tag is a keyword: `type: 'user/message'` is
;;;;     `:type :user/message`, `reason: {kind: 'completed'}` is
;;;;     `:reason (:kind :completed)`.  An event type is the one string a
;;;;     reader meets everywhere, and a keyword is what CL spells a closed
;;;;     set of names with.
;;;;
;;;;   SessionId is not a function
;;;;     `SessionId()` is `brandString`, which is `return value as T`, so there
;;;;     is nothing to port and nothing to validate: a session id here is a
;;;;     string.  `SessionSeq()` and `SessionLogOffset()` do validate, so both
;;;;     are kept, and they stay two functions rather than one because the two
;;;;     roles are not interchangeable in the original's types either.
;;;;     `-0' is not refused: it is the integer zero here, so the case the
;;;;     original's `Object.is(value, -0)` exists for cannot arise.
;;;;
;;;;   An empty object is `+EMPTY-OBJECT+`
;;;;     A plist that states no entries is NIL, and NIL is what false is spelled
;;;;     with, so the one place a session event carries an empty object —
;;;;     `session/end-seed`'s data — uses `EIKONAL.HARNESS.UTIL.JSON:+EMPTY-OBJECT+`, the
;;;;     keyword that package exists to spell it with.
;;;;
;;;;   A JSON boolean is T or NIL, and must be STATED
;;;;     `true`/`false` are T and NIL, and JSON null is the symbol `NULL` — the
;;;;     distinction that package's own header insists on.  So a field whose
;;;;     original type is `boolean` may not be read by value: `(getf header
;;;;     :is-seeded)` merges a stored `false' with an absent field, which loses
;;;;     exactly the bit a resume keys off.  `%STATED-KEY-P` tells the two
;;;;     apart, and `%JSON-BOOLEAN-P` admits only the two spellings.
;;;;
;;;;   `SESSION_FORMAT_VERSION' is a constant, not a type member
;;;;     The original's header declares `version: typeof
;;;;     SESSION_FORMAT_VERSION`, which makes the literal 3 the only admissible
;;;;     value.  A CL type cannot say that about a plist slot, so the version is
;;;;     checked where the header is validated, in ENVELOPE.LISP.

(in-package #:eikonal.harness.native.session)

;;; ---------------------------------------------------------------------------
;;; The format version and the log positions
;;; ---------------------------------------------------------------------------

(defconstant +session-format-version+ 5
  "The logical session format version stamped into every new header.

A single monotonic integer with no major/minor split.  A bump is decided by what
the writer emits, never by what a newer reader can accept: only a structural
change — the header shape, the event envelope, core event semantics, or the
surface mechanism — reaches that bar.  Adding an ordinary event type does not,
because the per-event `ignorable` marker covers vocabulary growth instead.  The
released migration rules are upstream's; v5 is the first native generation (see
`eikonal.harness/docs/session-format.md'), so the migration table is extended
here rather than upstream.  See
`.agents/notes/implemented/architecture/2026-08-31-released-session-format-migrations.md'.")

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer JavaScript represents exactly as a Number.

A Common Lisp integer is exact whatever its size, so this bound is not about
arithmetic here.  It is about the boundary: a sequence number or a timestamp
above it would arrive rounded at a JavaScript reader of the durable log.")

;;; ---------------------------------------------------------------------------
;;; Domain types (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; A log position and a session identity are the two shapes this module owns;
;;; JSON-VALUE is imported from EIKONAL.HARNESS.UTIL.VALUES, which already owns
;;; its (recursive, SATISFIES-based) definition.  The event itself is declared in
;;; EVENT.LISP because its class is defined there.

(deftype event-seq ()
  "One event's sequence number: a non-negative integer a JavaScript reader reads exactly."
  `(integer 0 ,+max-safe-integer+))

(deftype session-id ()
  "A session identity, the string the durable header mirrors."
  'string)

(declaim (inline %safe-integer-p %vector-push-extending))

(declaim
 (ftype (function (t) boolean) %safe-integer-p)
 (ftype (function ((vector t) t) (vector t)) %vector-push-extending)
 (ftype (function (t) event-seq) session-seq)
 (ftype (function (t) event-seq) session-log-offset))

(defun %safe-integer-p (value)
  "Whether VALUE is a non-negative integer a JavaScript reader represents exactly."
  (declare (optimize (speed 3) (safety 1)))
  (and (integerp value)
       (<= 0 value +max-safe-integer+)))

;;; ---------------------------------------------------------------------------
;;; The plist predicates every reader in this package shares
;;; ---------------------------------------------------------------------------
;;; These come first because the readers below use them: a file that compiles
;;; serially must define a function before the first call to it.

(defun %record-p (value)
  "Whether VALUE is a plist, which is what this port spells a JSON object with.

A non-empty proper even-length list qualifies.  NIL is false here rather than the
empty object — that is `+EMPTY-OBJECT+` — and a general vector is a JSON array, so
both are refused along with every scalar."
  (and (consp value)
       (loop for tail = value then (cddr tail)
             do (cond ((null tail) (return t))
                      ((not (consp tail)) (return nil))
                      ((not (consp (cdr tail))) (return nil))))))

(defun %vector-push-extending (vector value)
  "Append VALUE to VECTOR, answering the vector VECTOR may have become.

`VECTOR-PUSH-EXTEND' answers the INDEX it stored VALUE at, not the vector, and it
grows by calling `ADJUST-ARRAY', whose answer is reachable only from inside it.
So a caller that holds a reference to the vector — every caller here does, since
one log is read by the session, its surface manager, and its derived-message cache
— has to grow the vector itself and store the answer back."
  (declare (optimize (speed 3) (safety 1))
           (type (vector t) vector))
  (when (= (fill-pointer vector) (array-dimension vector 0))
    (setf vector (adjust-array vector (max 4 (* 2 (array-dimension vector 0))))))
  (vector-push value vector)
  vector)

(defun %plist-keys (plist)
  "The keys PLIST states, in order.

Reads keys rather than values, so a stated key holding NIL is still seen — the
distinction the original makes with `Object.hasOwn' and `getf' cannot."
  (loop for tail = plist then (cddr tail)
        while (consp tail)
        collect (car tail)))

(defun %stated-key-p (plist key)
  "Whether PLIST states KEY, whether or not the entry's value is NIL.

PLIST must be a record; see %RECORD-P."
  (and (member key (%plist-keys plist)) t))

(defun %json-boolean-p (value)
  "Whether VALUE is one of the two JSON booleans.

T is `true` and NIL is `false`; see EIKONAL.HARNESS.UTIL.JSON for why the symbol `NULL` is
neither — it is null, and a field whose original type is `boolean` has no null."
  (or (eq value t) (null value)))

(defun %array-p (value)
  "Whether VALUE is a general vector, which is what this port spells a JSON array with.

A string is a vector too, and so is a bit-vector; each of those has its own JSON
spelling, so neither is an array here.  This is the test EIKONAL.HARNESS.UTIL.VALUES makes,
and it has to be the same one: a payload whose `content' is a string must be
refused by both readers or by neither."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %event-seq-p (value)
  "Whether VALUE is a runtime value usable as an event sequence number.

Stands in for the original's `isEventSeq', the unvalidated admission used while
reading a candidate rather than an already-branded position."
  (%safe-integer-p value))

(defun %type-name (type)
  "TYPE spelled the way the original's error messages spell an event type.

A Common Lisp symbol prints its name in upper case and without quotes, and every
message in this module names a type the way a log on disk does, so the two are
converted here rather than at each call site."
  (format nil "\"~(~a~)\"" (string type)))

(defun %seq-text (value)
  "VALUE rendered the way the original's template literals render a position.

A number prints as itself and an absent one as NONE, which is what `undefined'
reads as in one of these messages.  A message may be built before the position
has been validated, so the rendering cannot signal."
  (cond ((null value) "none")
        ((integerp value) (format nil "~d" value))
        (t (format nil "~s" value))))

(defun session-seq (value)
  "Admit VALUE as the sequence number of one existing event in a session log.

VALUE must be a non-negative safe integer.  The answer is VALUE: a brand is a
type-level device with no runtime counterpart, so this is the validation the
original's `SessionSeq()` performs and nothing more."
  (unless (%safe-integer-p value)
    (error 'invalid-log-position-error :role "SessionSeq" :value value))
  value)

(defun session-log-offset (value)
  "Admit VALUE as a session log gap, prefix length, or read offset.

Same admission as SESSION-SEQ and the same answer; the two are separate
functions because they name two roles the original also keeps apart, and a log
offset may equal the event count while a sequence number never does."
  (unless (%safe-integer-p value)
    (error 'invalid-log-position-error :role "SessionLogOffset" :value value))
  value)

;;; ---------------------------------------------------------------------------
;;; Reading one event
;;; ---------------------------------------------------------------------------

(defgeneric event-type (event)
  (:documentation "EVENT's event type, the discriminant every reader switches on."))

(defmethod event-type (event)
  (getf event :type))

(defgeneric event-seq (event)
  (:documentation "EVENT's monotonic sequence number within its session."))

(defmethod event-seq (event)
  (getf event :seq))

(defgeneric event-time (event)
  (:documentation "EVENT's Unix epoch milliseconds."))

(defmethod event-time (event)
  (getf event :time))

(defgeneric event-data (event)
  (:documentation "EVENT's payload, whose shape EVENT-TYPE decides."))

(defmethod event-data (event)
  (getf event :data))

(defgeneric event-surface-op (event)
  (:documentation
   "How EVENT entered the ordered surface, or NIL for a log-only event.

:APPEND for the normal tail path, or a replace operation built by
MAKE-REPLACE-SURFACE-OP.  NIL means the marker is absent, which is also how a
marker stated as `undefined' reads; the two are one case in the original too,
whose test is `surfaceOp !== undefined'."))

(defmethod event-surface-op (event)
  (getf event :surface-op))

(defgeneric event-source-event-seqs (event)
  (:documentation
   "The earlier events EVENT derives from, or NIL when it cites none.

A general vector of sequence numbers, which is what a JSON array is here."))

(defmethod event-source-event-seqs (event)
  (getf event :source-event-seqs))

(defgeneric event-ignorable (event)
  (:documentation
   "Whether a reader may safely skip EVENT when it does not recognize its type.

T means the record is purely informational; NIL means required, which is also
what an absent marker reads.  An unrecognized required event must make a reader
refuse the log rather than silently drop it."))

(defmethod event-ignorable (event)
  (getf event :ignorable))

(defun make-replace-surface-op (start-seq end-seq)
  "Build the surface operation that shadows a range of current surface nodes.

START-SEQ and END-SEQ are inclusive sequence numbers of nodes already on the
surface; a single-node replacement states the same number twice.  The event
carrying it must cite every shadowed node in its `sourceEventSeqs'."
  (list :op :replace :start-seq start-seq :end-seq end-seq))

(defun replace-surface-op-p (op)
  "Whether OP is exactly the positional-replacement shape.

Exactly three entries, named `:OP', `:START-SEQ', and `:END-SEQ', with `:OP'
holding :REPLACE and both ends admitted as event sequences.  The original counts
own keys to refuse a fourth entry, which is what the length test does here."
  (and (consp op)
       (eql 6 (list-length op))
       (let ((keys (%plist-keys op)))
         (and (member :op keys)
              (member :start-seq keys)
              (member :end-seq keys)))
       (eq (getf op :op) :replace)
       (%event-seq-p (getf op :start-seq))
       (%event-seq-p (getf op :end-seq))))

(defun surface-op-start-seq (op)
  "The inclusive first sequence number a replace operation shadows."
  (getf op :start-seq))

(defun surface-op-end-seq (op)
  "The inclusive last sequence number a replace operation shadows."
  (getf op :end-seq))

;;; ---------------------------------------------------------------------------
;;; Reading one header
;;; ---------------------------------------------------------------------------
;;; The header is storage metadata kept outside the conversation log: it is not
;;; replayable state, so nothing in this module derives from it.

(defun session-header-version (header)
  "HEADER's logical format version."
  (getf header :version))

(defun session-header-id (header)
  "The session id HEADER mirrors."
  (getf header :id))

(defun session-header-created-at (header)
  "Unix epoch milliseconds HEADER records the session as created at."
  (getf header :created-at))

(defun session-header-cwd (header)
  "The absolute working directory HEADER names, or NIL for none."
  (getf header :cwd))

(defun session-header-parent-session (header)
  "The session HEADER was forked from, or NIL for a root session."
  (getf header :parent-session))

(defun session-header-is-seeded-p (header)
  "Whether the session HEADER belongs to contains a fork-inherited prefix.

The durable field holds a JSON boolean — T or NIL — and JSON null is the symbol
`NULL', which a reader must not confuse with a boolean.  This answers a Common
Lisp truth value, the way a `-P' reader must, and it treats anything that is not
T as unseeded, which is the one answer a resume keys off."
  (eq (getf header :is-seeded) t))

(defun session-header-origin (header)
  "HEADER's coarse product classification, :SUBAGENT for a delegated child."
  (getf header :origin))

(defun session-header-delegation-depth (header)
  "HEADER's delegation depth: NIL for a top-level session, parent depth + 1 below.

Persisted rather than derived, so a recursion budget survives a restart: a
runtime-only depth would reset a resumed child to top-level."
  (getf header :delegation-depth))

(defun session-header-agent-preset (header)
  "The agent preset HEADER's session was composed from, when the deployment
composes per session."
  (getf header :agent-preset))
