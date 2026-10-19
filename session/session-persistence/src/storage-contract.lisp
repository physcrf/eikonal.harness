;;;; storage-contract.lisp --- what every backend refuses identically
;;;;
;;;; Port of packages/session/session-persistence/src/storage-contract.ts.
;;;;
;;;; The version gate, the fail-closed event vocabulary, append-batch
;;;; materialization, and contiguity, in one place so every backend refuses the
;;;; same inputs with the same words.  A backend that reimplements any of it
;;;; drifts, and a log one backend accepts and another refuses is a log no user
;;;; can reason about.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The event vocabulary is a predicate, and a type must be interned
;;;;     `KNOWN_SESSION_EVENT_TYPES.has(type)' is KNOWN-SESSION-EVENT-TYPE-P,
;;;;     which matches a keyword by EQ.  EIKONAL.HARNESS.CORE.SESSION's own envelope states
;;;;     that interning a parsed type belongs to the persistence plugin, so a
;;;;     backend hands this function events whose types are already keywords; a
;;;;     type that is still a string is unknown here and the log is refused, which
;;;;     is the safe direction.
;;;;   A payload key is a keyword
;;;;     The retired `request/header' shape is read with GETF, so the `reason' key
;;;;     of a parsed payload must be the keyword `:REASON'.  The original reads
;;;;     the string key `reason', which is the same entry once the JSON reader has
;;;;     mapped it.
;;;;   `undefined' is NIL, and the two are one case
;;;;     `typeof data === \"object\" && data !== null' is `(consp data)': a plist
;;;;     is a cons and the empty object is a keyword here, so the two spellings
;;;;     the original's test distinguishes — a null payload and an absent one —
;;;;     are both refused by the same test rather than by two.
;;;;   A refused argument signals a SIMPLE-TYPE-ERROR
;;;;     The original throws a TypeError for non-JSON metadata and a bad
;;;;     `createdAt'; the condition type is the same judgement, and the format
;;;;     control carries the original's own sentence, which a plain TYPE-ERROR
;;;;     cannot — the same reading EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS records.

(in-package #:eikonal.harness.session.session-persistence)

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.

Defined here as well as in EIKONAL.HARNESS.CORE.SESSION because this module checks a
`createdAt' against the durable boundary rather than against the session
vocabulary, and a timestamp above this bound would arrive rounded on the other
side.")

;;; ---------------------------------------------------------------------------
;;; Diagnostics shared by the refusals
;;; ---------------------------------------------------------------------------

(defun %unsupported (reason location)
  "REASON with the raw artifact named, when the backend keeps one per session.

The suffix is what lets a user find the log a build refused to interpret, so it
is added by the only layer that knows where the artifact is."
  (if location
      (format nil "~a (raw log: ~a)" reason (getf location :path))
      reason))

(defun %event-type-name (type)
  "TYPE spelled the way the original's refusals spell an event type.

An event type is a keyword here and the original writes the string between
double quotes, so the printed name is downcased and quoted.  The rendering cannot
assume a symbol: it runs before anything has validated the type."
  (format nil "\"~(~a~)\"" type))

(defun %condition-text (condition)
  "CONDITION rendered as the detail a refusal carries.

A condition's report is its message.  The render is guarded because a report is
the one thing here that can itself signal, and it must not replace the failure it
is describing; the original's `String(error)' covers a thrown value that is not an
Error, and everything thrown in a Common Lisp image is a condition."
  (handler-case (princ-to-string condition)
    (error () (format nil "~s" condition))))

;;; ---------------------------------------------------------------------------
;;; Identity and version
;;; ---------------------------------------------------------------------------

(defun assert-stored-id (id meta)
  "Refuse stored metadata that is not bound to the requested session id.

A backend that resolved one session's artifact and read another's header would
otherwise answer with a log the caller never asked for."
  (unless (equal (getf meta :id) id)
    (error 'stored-session-identity-mismatch-error
           :requested id
           :stored (getf meta :id))))

(defun assert-version (meta &optional location)
  "Refuse a header that has not been restored to the current logical format.

The refusal is a format refusal rather than a corruption one: the log is intact,
and the direction of the version difference is what tells a user whether to
upgrade the harness or to abandon the log."
  (let ((version (getf meta :version)))
    (unless (eql version +session-format-version+)
      (error 'session-format-unsupported-error
             :message (%unsupported (session-format-version-refusal (getf meta :id) version)
                                    location)
             :location location))))

;;; ---------------------------------------------------------------------------
;;; The event vocabulary
;;; ---------------------------------------------------------------------------

(defun %assert-known-events (id events location)
  "Refuse any event type this build does not know, before anything is adopted.

Two shapes are refused: a type outside the vocabulary unless its writer marked it
`ignorable', and the one retired shape hiding under a known type — the removed
delta codec's full-header `fallback' reason.  Silently skipping an unknown
required event could reconstruct a wrong session, which is the one outcome a
reader must not risk."
  (loop for event across events
        for type = (getf event :type)
        do (unless (or (known-session-event-type-p type)
                       (eq (getf event :ignorable) t))
             (error 'session-format-unsupported-error
                    :message (%unsupported
                              (format nil "session \"~a\" contains event type ~a (seq ~a) unknown to this harness and not marked ignorable; refusing to interpret the log — it was likely written by a newer harness"
                                      id (%event-type-name type) (getf event :seq))
                              location)
                    :location location))
           (when (eq type :request/header)
             (let ((data (getf event :data)))
               (when (and (consp data) (eq (getf data :reason) :fallback))
                 (error 'session-format-unsupported-error
                        :message (%unsupported
                                  (format nil "session \"~a\" contains a request/header event (seq ~a) with the unsupported legacy reason \"fallback\"; refusing to interpret the log — it was written by a retired pre-release harness"
                                          id (getf event :seq))
                                  location)
                        :location location))))))

(defun validate-stored-events (meta events &optional location)
  "Validate one exclusively owned stored event vector in place.

Every record is adopted — validated and frozen — and the answer is the same
vector, whose elements may have been replaced.  Unknown event types and the
retired `fallback' reason are refused before anything is adopted, so a log this
build cannot interpret is refused whole rather than halfway.

An adoption failure is corruption, and is wrapped with CAUSE carrying it.  A
failure that is already a format refusal passes through unwrapped: the adoption
step may itself refuse a record as unsupported rather than damaged, and rebranding
that as corruption would tell a user their log is damaged when it is merely
newer."
  (let ((id (getf meta :id)))
    (%assert-known-events id events location)
    (handler-case
        (loop for index from 0 below (length events)
              do (setf (aref events index) (adopt-session-event (aref events index))))
      (error (condition)
        (if (typep condition 'session-format-unsupported-error)
            (error condition)
            (error 'session-persistence-corruption-error
                   :message (format nil "stored session \"~a\" failed validation: ~a"
                                    id (%condition-text condition))
                   :cause condition))))
    events))

;;; ---------------------------------------------------------------------------
;;; Materialization
;;; ---------------------------------------------------------------------------

(defun materialize-create-header (header)
  "Validate and deep-snapshot a header passed to CREATE in one traversal.

The answer is the detached lossless-JSON header, which is what the backend
stores: the copy shares no structure with the caller's value, so a later write to
the caller's header cannot change what a resume reads.  A `createdAt' outside the
range a JavaScript reader represents exactly is refused here rather than at the
next read, when the caller is no longer around to be told."
  (multiple-value-bind (snapshot present) (snapshot-json-value header)
    (unless present
      (error 'simple-type-error
             :datum header
             :expected-type 'json-value
             :format-control "session metadata must be losslessly JSON-serializable"))
    (let ((created-at (getf snapshot :created-at)))
      (unless (and (integerp created-at) (<= 0 created-at +max-safe-integer+))
        (error 'simple-type-error
               :datum created-at
               :expected-type `(integer 0 ,+max-safe-integer+)
               :format-control "session metadata createdAt must be a non-negative safe integer")))
    snapshot))

(defun materialize-append-batch (events)
  "Validate and deep-snapshot one append batch in a single traversal.

One traversal rather than a check followed by a copy: the checked value has to be
exactly the value persisted, and a second read could see a different one.  The
answer is detached, so a caller that mutates its batch afterwards cannot change
what a backend writes."
  (multiple-value-bind (batch present) (snapshot-json-value events)
    (unless present
      (error 'simple-type-error
             :datum events
             :expected-type 'json-value
             :format-control "session event batch is not losslessly JSON-serializable because it contains non-JSON-serializable data"))
    batch))

;;; ---------------------------------------------------------------------------
;;; Contiguity
;;; ---------------------------------------------------------------------------

(defun assert-contiguous (id events cursor)
  "Refuse a batch that does not contiguously continue the stored log.

CURSOR is the stored next sequence number, and every event's own sequence number
must be its offset from there.  The refusal names the expected number and the
index, because a batch that is merely stale and one with a hole in the middle are
different problems."
  (loop for index from 0 below (length events)
        for event = (aref events index)
        do (unless (eql (getf event :seq) (+ cursor index))
             (error 'append-seq-mismatch-error
                    :session-id id
                    :expected (+ cursor index)
                    :index index
                    :actual (getf event :seq)))))
