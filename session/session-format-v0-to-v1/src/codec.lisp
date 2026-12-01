;;;; codec.lisp --- the two released physical codecs
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/codec.ts.
;;;;
;;;; One physical JSON codec per released generation.  Both read the same body
;;;; layout and differ only in the version a header must state, which is what a
;;;; single builder parameterised by a version expresses better than two copies
;;;; of the same reader.
;;;;
;;;; A released log may carry an assistant turn as packed chunk runs instead of
;;;; one `assistant/chunk' row per chunk.  A packed row is decoded into a compact
;;;; run — three parallel vectors and the arithmetic that recovers a time and a
;;;; sequence number per chunk — and left unexpanded for whoever can consume the
;;;; run directly.  The expansion exists only for a sink that cannot, which is
;;;; why it is a closure the run carries rather than something done here.
;;;;
;;;; A recoverable scan is the whole of the recovery policy: a damaged row is
;;;; kept as the first issue and every later row is dropped from that point, but
;;;; a damaged or misnumbered `turn/end' is re-signalled at once, because a turn
;;;; boundary is what makes the remainder of a log interpretable at all.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A packed tag is a keyword
;;;;     `PACKED_TAGS' holds event types, and an event type is a keyword here, so
;;;;     the membership test is EQ and the `typeof type === "string"' guard
;;;;     becomes KEYWORDP.  The same holds for the `turn/end' boundary test.
;;;;   The two codec constants follow their builder
;;;;     Upstream the two `const's are initialised by hoisting before the function
;;;;     that builds them is declared.  A DEFPARAMETER evaluates its form when the
;;;;     file loads, so the builder is defined first here and the constants
;;;;     immediately after it.
;;;;   A packed run is a structure that includes the codec's own run
;;;;     `ReleasedAssistantChunkRun' is an interface extending
;;;;     `SessionFormatEventRun'.  Here it is a DEFSTRUCT that includes
;;;;     `SESSION-FORMAT-EVENT-RUN', so a run this codec emits is a run every
;;;;     context that accepts one already handles, and its RUN-TYPE slot defaults
;;;;     to `:RELEASED-ASSISTANT-CHUNKS'.
;;;;   The scan's two entry points are one plist of closures
;;;;     `scanRows' answers an object with `decodeRow' and `finish'.  Here it
;;;;     answers `(:decode-row FN :finish FN)', which is the same pair of closures
;;;;     over the same three variables.
;;;;   A member name in a message is the log's spelling
;;;;     A refusal that names a member renders it with %MEMBER-NAME when the name
;;;;     is a runtime value, and keeps the original's camelCase when it is a
;;;;     literal; the sequence number a gap refusal reports renders with
;;;;     %KEY-TEXT.  See `validation.lisp' for the same rule.
;;;;   `Object.hasOwn' is a plist walk
;;;;     Whether a member is present at all is %MEMBER-PRESENT-P, because a
;;;;     present false and an absent member are the same NIL in a plist.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

;;; ---------------------------------------------------------------------------
;;; The frozen member and tag lists
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +physical-header-required+ '(:type :version :id :created-at :delegation-depth)
  :test #'equalp
  :documentation "The physical header members a released generation always wrote.")

(alexandria:define-constant +physical-header-optional+ '(:cwd :parent-session :seed-length :origin :agent-preset)
  :test #'equalp
  :documentation "The physical header members a released generation wrote when it had them.

`seedLength' is the one member the physical header has and the logical header
does not: it states the inherited cut, and its presence is what makes the header
seeded.")

(alexandria:define-constant +packed-tags+ '(:text-chunks :reasoning-chunks :tool-call-chunks)
  :test #'equalp
  :documentation "The physical row types that stand for a run of `assistant/chunk' events.")

;;; ---------------------------------------------------------------------------
;;; The packed Assistant run
;;; ---------------------------------------------------------------------------

(defstruct (released-assistant-chunk-run
            (:include session-format-event-run (run-type :released-assistant-chunks)))
  "A released packed Assistant row, retained until v1-to-v2 embeds its stream.

TURN, STEP, LAST-SEQ, and LAST-TIME are the run's coordinates: the turn and step
every expanded chunk carries, and the sequence number and timestamp of the last
chunk, which the reader needs without expanding.  STREAM is the packed run
itself, kept as JSON so the v1-to-v2 edge can embed it verbatim rather than
re-encode it from parts."
  (turn nil)
  (step nil)
  (last-seq nil)
  (last-time nil)
  (stream nil))

(defun is-released-assistant-chunk-run (run)
  "Whether RUN carries the released Assistant chunk representation."
  (eq (session-format-event-run-run-type run) :released-assistant-chunks))

;;; ---------------------------------------------------------------------------
;;; The codecs
;;; ---------------------------------------------------------------------------

(defun create-released-codec (version)
  "Build the physical codec for released generation VERSION.

The answer is frozen in the original and a structure here; the contract that
matters is that nothing a caller can reach mutates it."
  (make-session-format-codec
   :version version
   :decode-header (lambda (value) (decode-header value version))
   :create-decoder
   (lambda (header-value recovery)
     (let* ((physical (decode-physical-header header-value version))
            (scanner (scan-rows (eq recovery :recoverable))))
       (make-session-format-artifact-decoder
        :header (getf physical :header)
        :header-inherited-event-count (getf physical :inherited-event-count)
        :decode-row (lambda (row-value sink)
                      (funcall (getf scanner :decode-row) row-value sink))
        :finish (lambda (sink)
                  (declare (ignore sink))
                  (funcall (getf scanner :finish)
                           (getf physical :inherited-event-count))
                  (getf physical :inherited-event-count)))))))

(defparameter released-v0-session-format-codec (create-released-codec 0)
  "Frozen physical JSON codec for the released v0 layout.")

(defparameter released-v1-session-format-codec (create-released-codec 1)
  "Frozen physical JSON codec for the shared-layout released v1 format.")

;;; ---------------------------------------------------------------------------
;;; The row scanner
;;; ---------------------------------------------------------------------------

(defun scan-rows (recoverable)
  "Build the stateful row scanner for one restore.

RECOVERABLE selects the recovery policy: a damaged or misnumbered row is kept as
the first issue and every later row is dropped, instead of failing at once.  The
answer is `(:decode-row FN :finish FN)', both closures over the row index, the
running event count, and the recorded issue."
  (let ((row-index 0)
        (event-count 0)
        (issue nil))
    (labels ((recover (condition)
               "Retain CONDITION as the first issue, or signal it when strict."
               (if recoverable
                   (progn (unless issue (setf issue condition)) t)
                   (error condition)))
             (decode-row (row-value sink)
               "Decode one physical row and settle what it stands for."
               (let ((current-row row-index))
                 (incf row-index)
                 (let ((packed nil)
                       (decoded nil))
                   (handler-case
                       (let* ((record (released-v0-record
                                       row-value
                                       (format nil "released Session row ~d" current-row)))
                              (type (getf record :type)))
                         (if (and (keywordp type) (member type +packed-tags+ :test #'eq))
                             (setf packed t
                                   decoded (decode-packed-run record type current-row))
                             (setf decoded (decode-event record current-row))))
                     (session-format-error (condition)
                       (recover condition)
                       (return-from decode-row nil))
                     (error (condition)
                       (recover (make-condition
                                 'session-format-error
                                 :message (format nil "released Session row ~d is malformed"
                                                  current-row)
                                 :cause condition))
                       (return-from decode-row nil)))
                   (when issue
                     (when (and (not packed) (eq (getf decoded :type) :turn/end))
                       (error issue))
                     (return-from decode-row nil))
                   (let ((seq (if packed
                                  (session-format-event-run-first-seq decoded)
                                  (getf decoded :seq))))
                     ;; Numeric equality, not EQL: a row whose seq arrived as JSON
                     ;; `0.0' is dense at 0 to the original (`0.0 !== 0' is false),
                     ;; while EQL would read it as a gap and drop the row.
                     (unless (and (realp seq) (= seq event-count))
                       (let ((gap (make-condition
                                   'session-format-error
                                   :message (format nil "released Session row ~d has seq gap (expected ~d, got ~a)"
                                                    current-row event-count (%key-text seq)))))
                         (unless recoverable (error gap))
                         (setf issue gap)
                         (when (and (not packed) (eq (getf decoded :type) :turn/end))
                           (error gap))
                         (return-from decode-row nil))))
                   (if packed
                       (progn
                         (incf event-count (session-format-event-run-event-count decoded))
                         (emit-run sink decoded))
                       (progn
                         (incf event-count)
                         (emit-event sink decoded))))))
             (finish (inherited-event-count)
               "Refuse an inherited cut the rows never reached."
               (when (> inherited-event-count event-count)
                 (error 'session-format-error
                        :message "Session inheritedEventCount exceeds its event count"))))
      (list :decode-row #'decode-row :finish #'finish))))

;;; ---------------------------------------------------------------------------
;;; The header
;;; ---------------------------------------------------------------------------

(defun decode-header (value version)
  "Decode one physical header into its logical metadata."
  (getf (decode-physical-header value version) :header))

(defun decode-physical-header (value version)
  "Decode one physical header and the inherited cut it states.

The answer is `(:header H :inherited-event-count N)'.  The logical header is
built here and validated by the shared logical validator, so the two readers
agree on what a header is by construction rather than by two copies of the same
checks."
  (let* ((label (format nil "released v~d physical header" version))
         (source (snapshot-session-format-json value label))
         (record (released-v0-record source label)))
    (assert-released-v0-keys record +physical-header-required+ +physical-header-optional+ label)
    (unless (and (eq (getf record :type) :session)
                 (eql (getf record :version) version))
      (error 'session-format-error
             :message (format nil "expected released v~d physical Session header" version)))
    (unless (stringp (getf record :id))
      (error 'session-format-error
             :message (format nil "released v~d header id must be a string" version)))
    (let ((created-at (session-format-count (getf record :created-at)
                                            (format nil "released v~d header createdAt" version)))
          (delegation-depth (session-format-count (getf record :delegation-depth)
                                                  (format nil "released v~d header delegationDepth"
                                                          version)))
          (seed-length (if (%member-present-p record :seed-length)
                           (session-format-count (getf record :seed-length)
                                                 (format nil "released v~d header seedLength" version))
                           0)))
      (dolist (key '(:cwd :parent-session :agent-preset))
        (when (and (%member-present-p record key) (not (stringp (getf record key))))
          (error 'session-format-error
                 :message (format nil "released v~d header ~a must be a string"
                                  version (%member-name key)))))
      (when (and (%member-present-p record :origin)
                 (not (eq (getf record :origin) :subagent)))
        (error 'session-format-error
               :message (format nil "released v~d header origin must be \"subagent\"" version)))
      (let ((header (append (list :version version
                                  :id (getf record :id)
                                  :created-at created-at)
                            (when (%member-present-p record :cwd)
                              (list :cwd (getf record :cwd)))
                            (when (%member-present-p record :parent-session)
                              (list :parent-session (getf record :parent-session)))
                            ;; A header that carries no SEED-LENGTH at all is the
                            ;; unseeded case rather than a malformed one, and the
                            ;; value the codec computes for it is the JSON boolean
                            ;; this port spells a boolean with — T or NIL — which
                            ;; is the same value the durable header's own
                            ;; `:is-seeded' holds.
                            (list :is-seeded (%member-present-p record :seed-length))
                            (when (%member-present-p record :origin)
                              (list :origin (getf record :origin)))
                            (list :delegation-depth delegation-depth)
                            (when (%member-present-p record :agent-preset)
                              (list :agent-preset (getf record :agent-preset))))))
        (assert-released-session-format-header header version)
        (list :header header :inherited-event-count seed-length)))))

;;; ---------------------------------------------------------------------------
;;; The rows
;;; ---------------------------------------------------------------------------

(defun decode-event (record row-index)
  "Decode one ordinary released event row.

A row that carries `sourceEventSeqs' gets its ranges flattened into the exact
sequence numbers they stand for, on a copy of the row so the caller's own value
is left as it was read."
  (if (%member-present-p record :source-event-seqs)
      (let* ((seq (session-format-count (getf record :seq)
                                        (format nil "released Session row ~d seq" row-index)))
             (copy (copy-list record)))
        (setf (getf copy :source-event-seqs)
              (decode-seq-ranges (getf record :source-event-seqs) seq))
        copy)
      record))

(defun decode-packed-run (row type row-index)
  "Decode one packed Assistant row into a compact run.

TYPE is the row's own tag, which names the chunk kind every member of the run
carries.  The run holds the payload, the gaps between consecutive timestamps,
and the two coordinates `lastTime' and `lastSeq' worked out here, so a reader
that only needs to skip the run never expands it."
  (let* ((label (format nil "released ~(~a~) row ~d" type row-index))
         (is-tool (eq type :tool-call-chunks)))
    (assert-released-v0-keys row '(:type :seq0 :time0 :data) nil label)
    (let* ((seq0 (session-format-count (getf row :seq0) (format nil "~a seq0" label)))
           (time0 (session-format-safe-integer (getf row :time0) (format nil "~a time0" label)))
           (data (released-v0-record (getf row :data) (format nil "~a data" label))))
      (assert-released-v0-keys data
                               (if is-tool
                                   '(:turn :step :index :id :dt :args)
                                   '(:turn :step :index :dt :texts))
                               (if is-tool '(:name) nil)
                               (format nil "~a data" label))
      (let ((payload (getf data (if is-tool :args :texts))))
        (unless (and (%array-p payload)
                     (plusp (length payload))
                     (loop for index from 0 below (length payload)
                           always (stringp (aref payload index))))
          (error 'session-format-error
                 :message (format nil "~a payload must be a non-empty string array" label)))
        (let ((gaps (getf data :dt)))
          (unless (and (%array-p gaps) (= (length gaps) (1- (length payload))))
            (error 'session-format-error
                   :message (format nil "~a dt length must match its payload" label)))
          (let ((last-time time0))
            (loop for index from 0 below (length gaps)
                  do (let ((valid-gap (session-format-safe-integer
                                       (aref gaps index)
                                       (format nil "~a dt member" label))))
                       (setf last-time (session-format-safe-integer
                                        (+ last-time valid-gap)
                                        (format nil "~a member time" label)))))
            (let ((turn (session-format-count (getf data :turn) (format nil "~a turn" label)))
                  (step (session-format-count (getf data :step) (format nil "~a step" label)))
                  (chunk-index (session-format-count (getf data :index)
                                                     (format nil "~a index" label))))
              (when (and is-tool
                         (or (not (and (stringp (getf data :id))
                                       (plusp (length (getf data :id)))))
                             (and (%member-present-p data :name)
                                  (not (stringp (getf data :name))))))
                (error 'session-format-error
                       :message (format nil "~a id and optional name must be strings" label)))
              (let* ((last-seq (session-format-count (+ seq0 (1- (length payload)))
                                                     (format nil "~a final seq" label)))
                     (stream (if is-tool
                                 (list* :type type
                                        :time0 time0
                                        :index chunk-index
                                        :dt gaps
                                        :id (getf data :id)
                                        (if (%member-present-p data :name)
                                            (list :name (getf data :name) :args payload)
                                            (list :args payload)))
                                 (list :type type
                                       :time0 time0
                                       :index chunk-index
                                       :dt gaps
                                       :texts payload))))
                (let ((run (make-released-assistant-chunk-run
                            :first-seq seq0
                            :event-count (length payload)
                            :turn turn
                            :step step
                            :last-seq last-seq
                            :last-time last-time
                            :stream stream)))
                  (setf (session-format-event-run-expand run)
                        (lambda () (expand-assistant-chunk-run run)))
                  run)))))))))

(defun expand-assistant-chunk-run (run)
  "Answer the `assistant/chunk' events a packed run stands for.

Each chunk takes the run's turn and step, its own sequence number, and a
timestamp recovered by adding the gaps up to its position; the chunk itself is
the delta an unpacked row would have carried."
  (let* ((stream (released-assistant-chunk-run-stream run))
         (type (getf stream :type))
         (gaps (getf stream :dt))
         (members (getf stream (if (eq type :tool-call-chunks) :args :texts)))
         (time (getf stream :time0)))
    (loop for index from 0 below (length members)
          collect (progn
                    (when (plusp index)
                      (incf time (aref gaps (1- index))))
                    (let ((member (aref members index)))
                      (list :type :assistant/chunk
                            :seq (+ (session-format-event-run-first-seq run) index)
                            :time time
                            :data (list :turn (released-assistant-chunk-run-turn run)
                                        :step (released-assistant-chunk-run-step run)
                                        :chunk (cond
                                                 ((eq type :text-chunks)
                                                  (list :type :text-delta
                                                        :index (getf stream :index)
                                                        :text member))
                                                 ((eq type :reasoning-chunks)
                                                  (list :type :reasoning-delta
                                                        :index (getf stream :index)
                                                        :text member))
                                                 (t
                                                  (list* :type :tool-call-delta
                                                         :index (getf stream :index)
                                                         :id (getf stream :id)
                                                         (if (%member-present-p stream :name)
                                                             (list :name (getf stream :name)
                                                                   :arguments-delta member)
                                                             (list :arguments-delta member))))))))))))

;;; ---------------------------------------------------------------------------
;;; The reference ranges
;;; ---------------------------------------------------------------------------

(defun %seq-number (value label)
  "VALUE as the sequence number it spells, with an integral float normalized.

A released log is JSON, where a JavaScript number has no integer/float split, so a
stored `5.0' means the sequence 5 — `Number.isSafeInteger(5.0)' is true — while
this port's reader keeps the two apart.  EIKONAL.HARNESS.CORE.SESSION's own SEQ-RANGES reader
normalizes the same way, so the same encoded list reads the same in both."
  (session-format-count
   (if (and (floatp value)
            (not (or (sb-ext:float-infinity-p value) (sb-ext:float-nan-p value)))
            (= value (floor value)))
       (floor value)
       value)
   label))

(defun decode-seq-ranges (value max-entries)
  "Flatten a released `sourceEventSeqs' list into exact sequence numbers.

A member is either one sequence number or a `[start, end]' pair standing for
every number in the closed range.  MAX-ENTRIES is the number of events before
this one, which bounds the whole list: a reference to a later event, or a range
that would run past it, is refused.  When the list contains a range the flattened
numbers must be strictly increasing, because a range is what makes an order
ambiguous where single numbers could not be."
  (unless (%array-p value)
    (error 'session-format-error :message "sourceEventSeqs must be an array"))
  (let ((output (make-array 0 :adjustable t :fill-pointer 0))
        (has-range nil))
    (loop for index from 0 below (length value)
          for entry = (aref value index)
          do (if (numberp entry)
                 (progn
                   (when (>= (fill-pointer output) max-entries)
                     (error 'session-format-error
                            :message "sourceEventSeqs exceeds its event seq"))
                   (vector-push-extend (%seq-number entry "sourceEventSeqs member")
                                       output))
                 (progn
                   (unless (and (%array-p entry) (= (length entry) 2))
                     (error 'session-format-error
                            :message "sourceEventSeqs range must be a [start, end] pair"))
                   (let ((start (%seq-number (aref entry 0)
                                                      "sourceEventSeqs range start"))
                         (end (%seq-number (aref entry 1)
                                                    "sourceEventSeqs range end")))
                     (when (or (< end start)
                               (> (+ (- end start) 1)
                                  (- max-entries (fill-pointer output))))
                       (error 'session-format-error
                              :message "sourceEventSeqs range exceeds its event seq"))
                     (loop for seq from start to end
                           do (vector-push-extend seq output))
                     (setf has-range t)))))
    (when (and has-range
               (loop for index from 1 below (length output)
                     thereis (<= (aref output index) (aref output (1- index)))))
      (error 'session-format-error
             :message "sourceEventSeqs ranges must be strictly increasing"))
    (coerce output 'vector)))
