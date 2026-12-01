;;;; assistant-stream.lisp --- the compact attempt stream and its readers
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/assistant-stream.ts).
;;;;
;;;; One model-stream attempt is recorded losslessly but compactly: consecutive
;;;; deltas for one block are packed into a run carrying the first timestamp, the
;;;; gaps between members, and the fragments, which keeps every original delta
;;;; boundary without keeping one record per chunk.  Everything else is recorded
;;;; raw.  The readers answer the questions a consumer asks of such a stream
;;;; without materializing its members, and EXPAND-ASSISTANT-STREAM is the
;;;; validating path for a stream read back at a durable boundary.
;;;;
;;;;   record  (:type :text-chunks :time0 1000 :index 0 :dt #(6)
;;;;            :texts #("hel" "lo"))
;;;;           (:type :reasoning-chunks …)
;;;;           (:type :tool-call-chunks :time0 1008 :index 1 :dt #(3)
;;;;            :id "call-1" [:name "run_code"] :args #("{" "}"))
;;;;           (:type :chunk :time 1020 :chunk CHUNK)
;;;;
;;;; Five differences from the original:
;;;;
;;;;   Safe integers are kept, negative zero is not
;;;;     `Number.isSafeInteger` guards every timestamp, index, and gap, because
;;;;     these records are JSON a JavaScript reader consumes; see TYPES.LISP.
;;;;     `Object.is(value, -0)` has no counterpart, because a CL integer has no
;;;;     negative zero to distinguish from zero.
;;;;
;;;;   The gap check is the bound alone
;;;;     `previous + gap === next` re-tests what `Number.isSafeInteger(gap)`
;;;;     already refused, guarding against a subtraction that lost precision.
;;;;     A CL integer is exact, so the second clause is unobservable.
;;;;
;;;;   A run is a mutable structure
;;;;     The original mutates the previous record in place as fragments arrive.
;;;;     That record is a DEFSTRUCT here, and SNAPSHOT converts it to the plist
;;;;     the vocabulary documents, which is what makes an earlier snapshot
;;;;     detached from later pushes.
;;;;;
;;;;   Records are trusted by ASSEMBLE-ASSISTANT-STREAM
;;;;     As upstream documents: that reader materializes no members and validates
;;;;     nothing, so a stream read at a durable boundary is expanded first.
;;;;
;;;;   A record's type tag prints as a keyword
;;;;     `Unsupported Assistant stream record "future"` becomes the same message
;;;;     over `:FUTURE`, for the reason ASSEMBLER.LISP gives.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; Reading a record
;;; ---------------------------------------------------------------------------

(defun record-type (record)
  "The tag RECORD is discriminated by."
  (getf record :type))

(defun record-time (record)
  "The timestamp a :CHUNK RECORD carries.

That record is the original's TimedStreamChunk, which is why it shares this
accessor group rather than having one of its own."
  (getf record :time))

(defun record-chunk (record)
  "The raw chunk a :CHUNK RECORD carries."
  (getf record :chunk))

(defun record-time0 (record)
  "The first member's timestamp a packed RECORD carries."
  (getf record :time0))

(defun record-index (record)
  "The block index a packed RECORD addresses."
  (getf record :index))

(defun record-dt (record)
  "The gaps between a packed RECORD's consecutive members.

Its length is one less than the member count, and each gap is a safe integer."
  (getf record :dt))

(defun record-texts (record)
  "The text fragments a :TEXT-CHUNKS or :REASONING-CHUNKS RECORD carries."
  (getf record :texts))

(defun record-id (record)
  "The call id a :TOOL-CALL-CHUNKS RECORD carries."
  (getf record :id))

(defun record-name (record)
  "The tool name a :TOOL-CALL-CHUNKS RECORD carries, or NIL when absent."
  (getf record :name))

(defun record-args (record)
  "The argument fragments a :TOOL-CALL-CHUNKS RECORD carries."
  (getf record :args))

(defun %has-key-p (plist key)
  "Whether PLIST states KEY, which is the original's `Object.hasOwn`.

A plist key is always visible, so presence is the whole test."
  (loop for (candidate) on plist by #'cddr
        thereis (eq candidate key)))

;;; ---------------------------------------------------------------------------
;;; One mutable record under construction
;;; ---------------------------------------------------------------------------

(defstruct (stream-run (:constructor %make-stream-run
                                      (&key type time0 index id name name-present
                                            time chunk)))
  "One record the accumulator is still appending to.

A packed run grows its DT, TEXTS, or ARGS vector in place; a raw chunk record
uses TIME and CHUNK and leaves the packed slots empty.  LAST-TIME is the
timestamp of the most recent member, which is what the next gap is measured from,
and it is dropped from every snapshot."
  type
  time0
  index
  (dt (make-array 4 :adjustable t :fill-pointer 0))
  (texts (make-array 4 :adjustable t :fill-pointer 0))
  id
  name
  (name-present nil)
  (args (make-array 4 :adjustable t :fill-pointer 0))
  last-time
  time
  chunk)

(defun %plain (vector)
  "VECTOR's elements as a fresh vector with no fill pointer.

A snapshot hands out plain vectors so that a later push into the run's own vector
cannot reach a record already published."
  (subseq vector 0))

(defun %snapshot-run (run)
  "RUN as the plist the record vocabulary documents.

LAST-TIME is dropped, which is the original's `const { lastTime, ...durable }`.
The member vectors are copied, so an earlier snapshot is detached from later
pushes; a raw chunk record shares its chunk, which is already a detached
snapshot."
  (case (stream-run-type run)
    (:chunk (list :type :chunk :time (stream-run-time run) :chunk (stream-run-chunk run)))
    (:tool-call-chunks
     (let ((record (list :type :tool-call-chunks
                         :time0 (stream-run-time0 run)
                         :index (stream-run-index run)
                         :dt (%plain (stream-run-dt run))
                         :id (stream-run-id run))))
       (when (stream-run-name-present run)
         (setf record (append record (list :name (stream-run-name run)))))
       (append record (list :args (%plain (stream-run-args run))))))
    (t (list :type (stream-run-type run)
             :time0 (stream-run-time0 run)
             :index (stream-run-index run)
             :dt (%plain (stream-run-dt run))
             :texts (%plain (stream-run-texts run))))))

;;; ---------------------------------------------------------------------------
;;; Admission checks
;;; ---------------------------------------------------------------------------

(defun %safe-time (value)
  "VALUE as a stream timestamp, or a signal when it cannot be one."
  (unless (%safe-integer-p value)
    (error 'assistant-stream-time-not-safe-integer-error :value value))
  value)

(defun %safe-index (value label)
  "VALUE as a block index, or a signal when it cannot be one."
  (unless (and (%safe-integer-p value) (not (minusp value)))
    (error 'assistant-stream-index-not-safe-integer-error :label label))
  value)

(defun %snapshot-chunk (chunk)
  "A detached copy of CHUNK, which has to survive the JSON boundary."
  (multiple-value-bind (copy lossless) (eikonal.harness.util.values:snapshot-json-value chunk)
    (unless lossless
      (error 'assistant-stream-chunk-not-lossless-error))
    copy))

(defun %safe-gap (previous next)
  "The gap between two member timestamps, or NIL when it cannot be recorded.

A gap outside the safe range is refused rather than recorded, because the reader
reconstructs a member time by adding gaps to the first one and an inexact gap
would put every later member somewhere else."
  (let ((gap (- next previous)))
    (when (%safe-integer-p gap)
      gap)))

;;; ---------------------------------------------------------------------------
;;; The accumulator
;;; ---------------------------------------------------------------------------

(defclass assistant-stream-accumulator ()
  ((records :initform '() :accessor %accumulator-records))
  (:documentation
   "Incrementally compacts one attempt without retaining a second raw-chunk list.

PUSH admits one timed chunk and returns a detached copy for live publication;
SNAPSHOT returns the whole compact stream, which is what a durable event stores.
Consecutive deltas for one block and one index are packed into a run; a delta
that cannot be packed, and every block boundary, usage, and finish chunk, is
recorded raw."))

(defun make-assistant-stream-accumulator ()
  "Return a fresh accumulator holding no chunks."
  (make-instance 'assistant-stream-accumulator))

(defun %accumulator-previous (accumulator)
  "The most recent record, or NIL when the accumulator is empty."
  (car (%accumulator-records accumulator)))

(defun %accumulator-admit-text (accumulator previous time chunk)
  "Admit one text or reasoning delta CHUNK at TIME.

A delta joins the previous record when that record is a run of the same kind for
the same index and the gap from its last member is recordable; otherwise it opens
a new run.  The gap is what lets a reader reconstruct every member's timestamp
from the first one, so an unrecordable gap starts a new run instead."
  (%safe-index (stream-chunk-index chunk) (stream-chunk-type chunk))
  (unless (stringp (stream-chunk-text chunk))
    (error 'assistant-stream-text-not-string-error :type (stream-chunk-type chunk)))
  (let* ((run-type (if (eq (stream-chunk-type chunk) :text-delta)
                       :text-chunks
                       :reasoning-chunks))
         (index (stream-chunk-index chunk))
         (text (stream-chunk-text chunk))
         (same (and previous
                    (eq (stream-run-type previous) run-type)
                    (eql (stream-run-index previous) index)))
         (gap (and same (%safe-gap (stream-run-last-time previous) time))))
    (if (and same gap)
        (progn (vector-push-extend gap (stream-run-dt previous))
               (vector-push-extend text (stream-run-texts previous))
               (setf (stream-run-last-time previous) time))
        (let ((run (%make-stream-run :type run-type :time0 time :index index)))
          (vector-push-extend text (stream-run-texts run))
          (setf (stream-run-last-time run) time)
          (push run (%accumulator-records accumulator))))))

(defun %accumulator-admit-tool-call (accumulator previous time chunk)
  "Admit one tool-call delta CHUNK at TIME.

A delta joins the previous run only when the index, the call id, the presence of
a name, and the name itself all match, and the gap is recordable.  A provider
names the tool on the first delta of a call and omits the member after, so
presence is compared as well as value: a delta that states an empty name is a
different call shape from one that states none.

An empty id or an empty name is admitted as a raw chunk instead, because neither
can be packed: the id is what correlates the call, and an empty name is how a
provider reports that no tool is being called."
  (%safe-index (stream-chunk-index chunk) :tool-call-delta)
  (unless (stringp (stream-chunk-id chunk))
    (error 'tool-call-delta-member-not-string-error :member "id"))
  (when (and (%has-key-p chunk :name) (not (stringp (stream-chunk-name chunk))))
    (error 'tool-call-delta-member-not-string-error :member "name"))
  (unless (stringp (stream-chunk-arguments-delta chunk))
    (error 'tool-call-delta-member-not-string-error :member "argumentsDelta"))
  (let ((id (stream-chunk-id chunk))
        (name (stream-chunk-name chunk))
        (arguments (stream-chunk-arguments-delta chunk))
        (index (stream-chunk-index chunk))
        (name-present (%has-key-p chunk :name)))
    (if (or (zerop (length id)) (equal name ""))
        (%accumulator-admit-raw accumulator time chunk)
        (let* ((packed (and previous (eq (stream-run-type previous) :tool-call-chunks)))
               (same (and packed
                          (eql (stream-run-index previous) index)
                          (equal (stream-run-id previous) id)
                          (eq (stream-run-name-present previous) name-present)
                          (equal (stream-run-name previous) name)))
               (gap (and same (%safe-gap (stream-run-last-time previous) time))))
          (if (and same gap)
              (progn (vector-push-extend gap (stream-run-dt previous))
                     (vector-push-extend arguments (stream-run-args previous))
                     (setf (stream-run-last-time previous) time))
              (let ((run (%make-stream-run :type :tool-call-chunks :time0 time
                                           :index index :id id
                                           :name name :name-present name-present)))
                (vector-push-extend arguments (stream-run-args run))
                (setf (stream-run-last-time run) time)
                (push run (%accumulator-records accumulator))))))))

(defun %accumulator-admit-raw (accumulator time chunk)
  "Admit CHUNK as a raw record at TIME.

Every chunk the accumulator never packs lands here, and so does a degenerate
tool-call delta that no run can carry."
  (push (%make-stream-run :type :chunk :time time :chunk chunk)
        (%accumulator-records accumulator)))

(defun accumulator-push (accumulator value)
  "Add one timed chunk VALUE to the compact attempt stream.

VALUE is a plist carrying :TIME and :CHUNK.  The result is a detached copy for
assembly and live publication, which is not the record stored: a run keeps only
the fragments and the gaps, so what comes back is the chunk as it arrived."
  (let* ((time (%safe-time (getf value :time)))
         (chunk (%snapshot-chunk (getf value :chunk)))
         (previous (%accumulator-previous accumulator)))
    (case (stream-chunk-type chunk)
      ((:text-delta :reasoning-delta)
       (%accumulator-admit-text accumulator previous time chunk))
      (:tool-call-delta
       (%accumulator-admit-tool-call accumulator previous time chunk))
      ((:block-start :block-end :usage :finish)
       (%accumulator-admit-raw accumulator time chunk))
      (t (eikonal.harness.util.values:assert-never chunk "AssistantStreamAccumulator.push")))
    (list :time time :chunk chunk)))

(defun accumulator-snapshot (accumulator)
  "Return the current compact attempt stream, as a detached record vector.

Each record is freshly built, so a caller that keeps one snapshot while pushing
more chunks holds a view that later pushes cannot change."
  (coerce (mapcar #'%snapshot-run (reverse (%accumulator-records accumulator)))
          'vector))

;;; ---------------------------------------------------------------------------
;;; Validating a durable stream
;;; ---------------------------------------------------------------------------

(defun %string-array-p (value)
  "Whether VALUE is a vector of strings, the original's `stringArray`."
  (and (vectorp value)
       (every #'stringp value)))

(defun %exact-keys-p (record keys)
  "Whether RECORD states exactly KEYS, with no extras and no repeats.

The original counts `Object.keys(record)` and then requires every expected key to
be own; counting first is what refuses an extra member, which is how a record
written by a newer producer is refused rather than silently half-read."
  (let ((present (loop for (key) on record by #'cddr collect key)))
    (and (= (length present) (length keys))
         (= (length (remove-duplicates present :test #'eq)) (length present))
         (every (lambda (key) (member key present :test #'eq)) keys))))

(defun %validate-run (record members label)
  "Check RECORD's packed-run members, MEMBERS being the fragment count."
  (%safe-time (record-time0 record))
  (%safe-index (record-index record) label)
  (let ((dt (record-dt record)))
    (unless (and (vectorp dt) (every #'%safe-integer-p dt))
      (error 'assistant-stream-dt-not-safe-integers-error :label label))
    (unless (= (length dt) (1- members))
      (error 'assistant-stream-dt-length-error :label label))
    (let ((time (record-time0 record)))
      (loop for gap across dt
            do (setf time (+ time gap))
               (unless (%safe-integer-p time)
                 (error 'assistant-stream-member-times-not-safe-integers-error
                        :label label))))))

(defun %validate-record (value)
  "Return VALUE as a validated record, or signal.

A record read at a durable boundary is checked before anything reads it, because
the readers above trust their input and would otherwise carry a malformed
timestamp or a misaligned gap into a reconstruction."
  (unless (consp value)
    (error 'assistant-stream-record-not-object-error))
  (let ((type (record-type value)))
    (case type
      ((:text-chunks :reasoning-chunks)
       (unless (%exact-keys-p value '(:type :time0 :index :dt :texts))
         (error 'assistant-stream-record-keys-error :type type
                :keys '(:type :time0 :index :dt :texts)))
       (let ((texts (record-texts value)))
         (unless (%string-array-p texts)
           (error 'assistant-stream-texts-not-string-array-error :type type))
         (when (zerop (length texts))
           (error 'assistant-stream-texts-empty-error :type type))
         (%validate-run value (length texts) type)
         value))
      (:tool-call-chunks
       (let* ((named (%has-key-p value :name))
              (keys (if named
                        '(:type :time0 :index :dt :id :name :args)
                        '(:type :time0 :index :dt :id :args))))
         (unless (%exact-keys-p value keys)
           (error 'assistant-stream-record-keys-error :type type :keys keys))
         (let ((args (record-args value))
               (id (record-id value))
               (name (record-name value)))
           (unless (%string-array-p args)
             (error 'tool-call-chunks-args-not-string-array-error))
           (when (zerop (length args))
             (error 'tool-call-chunks-args-empty-error))
           (unless (and (stringp id) (plusp (length id)))
             (error 'tool-call-chunks-member-not-non-empty-string-error :member "id"))
           (when (and named (or (not (stringp name)) (zerop (length name))))
             (error 'tool-call-chunks-member-not-non-empty-string-error :member "name"))
           (%validate-run value (length args) type)
           value)))
      (:chunk
       (unless (%exact-keys-p value '(:type :time :chunk))
         (error 'assistant-stream-record-keys-error :type "chunk"
                :keys '(:type :time :chunk)))
       (%safe-time (record-time value))
       (unless (consp (record-chunk value))
         (error 'assistant-stream-raw-chunk-not-lossless-error))
       (handler-case
           (let ((chunk (%snapshot-chunk (record-chunk value))))
             (list :type :chunk :time (record-time value) :chunk chunk))
         (error () (error 'assistant-stream-raw-chunk-not-lossless-error))))
      (t (error 'assistant-stream-record-unsupported-error :type type)))))

(defun %run-member-chunk (record fragment)
  "The delta one packed RECORD's member FRAGMENT stands for.

A tool-call member carries the name only when the run does, which is how a delta
that states no name stays distinguishable from one that states an empty one."
  (case (record-type record)
    (:text-chunks
     (list :type :text-delta :index (record-index record) :text fragment))
    (:reasoning-chunks
     (list :type :reasoning-delta :index (record-index record) :text fragment))
    (t (let ((chunk (list :type :tool-call-delta
                          :index (record-index record)
                          :id (record-id record))))
         (when (%has-key-p record :name)
           (setf chunk (append chunk (list :name (record-name record)))))
         (append chunk (list :arguments-delta fragment))))))

(defun expand-assistant-stream (stream)
  "Expand compact records into the exact timed chunk sequence.

Every original delta boundary is preserved: a run's members are re-emitted as
individual deltas with their reconstructed timestamps, and a raw chunk is
re-emitted as it stands.  The result is detached from STREAM."
  (let ((chunks '()))
    (loop for candidate across stream
          for record = (%validate-record candidate)
          do (if (eq (record-type record) :chunk)
                 (push (list :time (record-time record) :chunk (record-chunk record))
                       chunks)
                 (let* ((type (record-type record))
                        (members (if (eq type :tool-call-chunks)
                                     (record-args record)
                                     (record-texts record)))
                        (dt (record-dt record))
                        (time (record-time0 record)))
                   (dotimes (position (length members))
                     (when (plusp position)
                       (incf time (aref dt (1- position))))
                     (push (list :time time
                                 :chunk (%run-member-chunk record (aref members position)))
                           chunks)))))
    (coerce (nreverse chunks) 'vector)))

;;; ---------------------------------------------------------------------------
;;; Classifying one chunk
;;; ---------------------------------------------------------------------------

(defun %block-visible-p (block)
  "Whether a completed BLOCK contributes reader-visible transcript content.

A text or reasoning block counts only with non-whitespace content; a block of any
other kind counts, except a tool call, which is protocol rather than content."
  (let ((type (content-block-type block)))
    (cond ((eq type :tool-call) nil)
          ((or (eq type :text) (eq type :reasoning))
           (%has-non-whitespace (content-block-text block)))
          (t t))))

(defun is-token-delta (chunk)
  "Whether CHUNK carries the model's first output token for latency measurement.

True for a non-empty text, reasoning, or tool-call argument fragment, and for
every name-bearing tool-call delta; false for block, usage, and finish chunks."
  (case (stream-chunk-type chunk)
    ((:text-delta :reasoning-delta) (plusp (length (stream-chunk-text chunk))))
    (:tool-call-delta (or (plusp (length (stream-chunk-arguments-delta chunk)))
                          (%has-key-p chunk :name)))
    (t nil)))

(defun is-visible-chunk (chunk)
  "Whether CHUNK by itself contributes reader-visible transcript content.

Text and reasoning count only with non-whitespace content, streamed as a delta or
completed as a block; a block of any other kind counts at its start and its end,
except a tool call.  Usage and finish never count."
  (case (stream-chunk-type chunk)
    ((:text-delta :reasoning-delta) (%has-non-whitespace (stream-chunk-text chunk)))
    (:block-start (not (member (stream-chunk-block-type chunk)
                               '(:text :reasoning :tool-call))))
    (:block-end (%block-visible-p (stream-chunk-block chunk)))
    (t nil)))

(defun chunk-has-visible-text (chunk)
  "Whether CHUNK carries non-whitespace text.

Reasoning, tool calls, and other block kinds never count."
  (cond ((eq (stream-chunk-type chunk) :text-delta)
         (%has-non-whitespace (stream-chunk-text chunk)))
        ((eq (stream-chunk-type chunk) :block-end)
         (let ((block (stream-chunk-block chunk)))
           (and (eq (content-block-type block) :text)
                (%has-non-whitespace (content-block-text block)))))
        (t nil)))

;;; ---------------------------------------------------------------------------
;;; Reading a packed run
;;; ---------------------------------------------------------------------------

(defun %first-run-member-time (run predicate)
  "The time of the first member of RUN that PREDICATE accepts, or NIL.

The scan stops at that member, so a caller that pays for each fragment read pays
only for the ones it examined."
  (let* ((type (record-type run))
         (fragments (if (eq type :tool-call-chunks) (record-args run) (record-texts run)))
         (dt (record-dt run))
         (time (record-time0 run)))
    (dotimes (position (length fragments))
      (when (plusp position)
        (incf time (aref dt (1- position))))
      (when (funcall predicate (aref fragments position))
        (return-from %first-run-member-time time)))
    nil))

(defun run-first-token-time (run)
  "The time of RUN's first member that IS-TOKEN-DELTA accepts, or NIL.

A name-bearing tool-call run starts at its first member, because the name is the
token; otherwise the first non-empty fragment decides."
  (if (and (eq (record-type run) :tool-call-chunks) (%has-key-p run :name))
      (record-time0 run)
      (%first-run-member-time run (lambda (fragment) (plusp (length fragment))))))

(defun run-first-visible-time (run)
  "The time of RUN's first non-whitespace member, or NIL.

A tool-call run has none, because tool calls are protocol rather than content."
  (unless (eq (record-type run) :tool-call-chunks)
    (%first-run-member-time run #'%has-non-whitespace)))

;;; ---------------------------------------------------------------------------
;;; Reading a whole stream
;;; ---------------------------------------------------------------------------

(defun assistant-stream-first-token-time (stream)
  "The time of STREAM's first token, or NIL when it carries none.

The scan stops at the first qualifying record."
  (loop for record across stream
        do (let ((time (if (eq (record-type record) :chunk)
                           (when (is-token-delta (record-chunk record)) (record-time record))
                           (run-first-token-time record))))
             (when time
               (return-from assistant-stream-first-token-time time))))
  nil)

(defun assistant-stream-has-visible-content (stream)
  "Whether a transcript reader would see anything from STREAM."
  (some (lambda (record)
          (if (eq (record-type record) :chunk)
              (is-visible-chunk (record-chunk record))
              (not (null (run-first-visible-time record)))))
        stream))

(defun assistant-stream-has-visible-text (stream)
  "Whether STREAM contributes visible text.

Only a text run or a text delta or block counts; reasoning does not."
  (some (lambda (record)
          (cond ((eq (record-type record) :text-chunks)
                 (some #'%has-non-whitespace (record-texts record)))
                ((eq (record-type record) :chunk)
                 (chunk-has-visible-text (record-chunk record)))
                (t nil)))
        stream))

(defun last-assistant-stream-chunk (stream type)
  "STREAM's final raw chunk of TYPE, or NIL when it has none.

TYPE is one of the chunk tags the accumulator never packs, so every occurrence is
a raw record.  The scan runs backwards and stops at the first hit."
  (loop for position from (1- (length stream)) downto 0
        for record = (aref stream position)
        when (and (eq (record-type record) :chunk)
                  (eq (stream-chunk-type (record-chunk record)) type))
          do (return-from last-assistant-stream-chunk (record-chunk record)))
  nil)

(defun assistant-stream-chunks (stream type)
  "Every raw chunk of TYPE in STREAM, in stream order."
  (let ((chunks '()))
    (loop for record across stream
          when (and (eq (record-type record) :chunk)
                    (eq (stream-chunk-type (record-chunk record)) type))
            do (push (record-chunk record) chunks))
    (coerce (nreverse chunks) 'vector)))

(defun join-assistant-stream-text (stream)
  "Every streamed text fragment joined in stream order.

Reasoning and tool-call fragments are excluded, so this answers what the model
said rather than what it thought or called."
  (with-output-to-string (out)
    (loop for record across stream
          do (cond ((eq (record-type record) :text-chunks)
                    (loop for text across (record-texts record) do (write-string text out)))
                   ((and (eq (record-type record) :chunk)
                         (eq (stream-chunk-type (record-chunk record)) :text-delta))
                    (write-string (stream-chunk-text (record-chunk record)) out))))))

;;; ---------------------------------------------------------------------------
;;; Feeding an assembler without materializing members
;;; ---------------------------------------------------------------------------

(defun assemble-assistant-stream (stream &optional (assembler (make-block-assembler)))
  "Feed STREAM into ASSEMBLER without materializing its members.

Each run contributes one delta carrying its joined fragments, which assembles the
same blocks as the original per-member deltas would, because assembly only
concatenates them.  Raw chunks are pushed as recorded.

The records are trusted, not validated: expand a stream read at a durable
boundary with EXPAND-ASSISTANT-STREAM first."
  (loop for record across stream
        for type = (record-type record)
        do (case type
             (:chunk (assembler-push assembler (record-chunk record)))
             (:text-chunks
              (assembler-push assembler (list :type :text-delta
                                              :index (record-index record)
                                              :text (join-fragments (record-texts record)))))
             (:reasoning-chunks
              (assembler-push assembler (list :type :reasoning-delta
                                              :index (record-index record)
                                              :text (join-fragments (record-texts record)))))
             (:tool-call-chunks
              (let ((chunk (list :type :tool-call-delta
                                 :index (record-index record)
                                 :id (record-id record))))
                (when (%has-key-p record :name)
                  (setf chunk (append chunk (list :name (record-name record)))))
                (assembler-push assembler
                                (append chunk (list :arguments-delta
                                                    (join-fragments (record-args record)))))))
             (t (eikonal.harness.util.values:assert-never record "assembleAssistantStream"))))
  assembler)

(defun join-fragments (fragments)
  "FRAGMENTS as one string."
  (with-output-to-string (out)
    (loop for fragment across fragments do (write-string fragment out))))
