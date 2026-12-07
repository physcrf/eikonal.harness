;;;; codec.lisp --- the frozen released-v2 physical codec
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/src/codec.ts.
;;;;
;;;; The physical JSON codec for the second released generation.  It reads and
;;;; writes the same body layout as the first generation with one difference: a
;;;; row's `sourceEventSeqs' may be stored compactly, three or more consecutive
;;;; numbers standing for one inclusive pair, so the reader flattens the ranges
;;;; back into exact sequence numbers and the writer compacts a strictly
;;;; increasing list back into them.
;;;;
;;;; A recoverable scan is the whole of the recovery policy: a damaged row is
;;;; kept as the first issue and every later row is dropped from that point, but
;;;; a damaged or misnumbered `turn/end' is re-signalled at once, because a turn
;;;; boundary is what makes the remainder of a log interpretable at all.  The
;;;; inherited cut is derived here rather than stated in the header: the last
;;;; `session/end-seed' whose payload says `inherited: true' is the cut, and a
;;;; seeded header without one, or an unseeded header with one, is refused.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The codec and its encoder are two structures
;;;;     Upstream `releasedV2SessionFormatCodec' implements both
;;;;     `SessionFormatCodec' and `SessionFormatCurrentEncoder'.  This port's
;;;;     seam spells those with two structures, so the reader is
;;;;     `RELEASED-V2-SESSION-FORMAT-CODEC' and the writer is
;;;;     `RELEASED-V2-SESSION-FORMAT-ENCODER'.
;;;;   The two constants follow their builders
;;;;     A DEFPARAMETER evaluates its form when the file loads, so the codec and
;;;;     the encoder are defined before the constants that hold them.
;;;;   A member name in a refusal is the log's spelling
;;;;     The optional header members are named as the wire spells them
;;;;     (`parentSession', `agentPreset'), because that is what the original's
;;;;     key array carries; a member drawn from a plist keys the refusal with
;;;;     %MEMBER-NAME.  See `validation.lisp' for the same rule.
;;;;   `Object.hasOwn' is a plist walk
;;;;     Whether a member is present at all is %MEMBER-PRESENT-P.
;;;;   `Array.isArray' is %ARRAY-P
;;;;     A string is a vector in Common Lisp, so the element type is what tells
;;;;     the two apart.

(in-package #:eikonal.harness.session.session-format-v1-to-v2)

;;; ---------------------------------------------------------------------------
;;; The frozen member lists
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +physical-header-required+ '(:type :version :id :created-at :is-seeded :delegation-depth)
  :test #'equalp
  :documentation "The physical header members the released-v2 writer always writes.")

(alexandria:define-constant +physical-header-optional+ '(:cwd :parent-session :origin :agent-preset)
  :test #'equalp
  :documentation "The physical header members the released-v2 writer writes when it has them.")

(alexandria:define-constant +row-required+ '(:type :seq :time :data)
  :test #'equalp
  :documentation "The row members every released-v2 row carries.")

(alexandria:define-constant +row-optional+ '(:ignorable :source-event-seqs :surface-op)
  :test #'equalp
  :documentation "The row members a released-v2 row may add.")

(defparameter +row-keys+ (append +row-required+ +row-optional+)
  "Every member a released-v2 row may carry.")

;;; ---------------------------------------------------------------------------
;;; The shape checks
;;; ---------------------------------------------------------------------------

(defun %json-record (value label)
  "Admit VALUE as one plain JSON object, and answer it."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a must be an object" label)))
  value)

(defun %exact-keys (record required optional label)
  "Require every member in REQUIRED and no member outside REQUIRED plus OPTIONAL.

The missing member is reported before the unexpected one.  The message differs
from the logical validator's: `lacks X', not `lacks required field X', which is
what the original's `exactKeys' writes."
  (let ((missing (loop for key in required
                       unless (%member-present-p record key) return key)))
    (when missing
      (error 'session-format-error
             :message (format nil "~a lacks ~a" label (%member-name missing)))))
  (let ((unexpected (loop for tail on record by #'cddr
                          for key = (car tail)
                          unless (or (member key required :test #'eq)
                                     (member key optional :test #'eq))
                            return key)))
    (when unexpected
      (error 'session-format-error
             :message (format nil "~a has unexpected field ~a" label (%member-name unexpected)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The header
;;; ---------------------------------------------------------------------------

(defun decode-physical-header (value)
  "Decode one physical header into its logical metadata."
  (let* ((label "released v2 physical header")
         (snapshot (snapshot-session-format-json value label))
         (record (%json-record snapshot label)))
    (%exact-keys record +physical-header-required+ +physical-header-optional+ label)
    (unless (and (eq (getf record :type) :session)
                 (eql (getf record :version) 2))
      (error 'session-format-error
             :message "expected released v2 physical Session header"))
    (unless (stringp (getf record :id))
      (error 'session-format-error
             :message "released v2 header id must be a string"))
    (let ((created-at (session-format-count (getf record :created-at)
                                            "released v2 header createdAt"))
          (delegation-depth (session-format-count (getf record :delegation-depth)
                                                  "released v2 header delegationDepth"))
          (seeded (getf record :is-seeded)))
      (unless (or (eq seeded t) (null seeded))
        (error 'session-format-error
               :message "released v2 header isSeeded must be boolean"))
      ;; The optional string members are named as the wire spells them.
      (dolist (entry '((:cwd . "cwd")
                       (:parent-session . "parentSession")
                       (:agent-preset . "agentPreset")))
        (when (and (%member-present-p record (car entry))
                   (not (stringp (getf record (car entry)))))
          (error 'session-format-error
                 :message (format nil "released v2 header ~a must be a string"
                                  (cdr entry)))))
      (when (and (%member-present-p record :origin)
                 (not (eq (getf record :origin) :subagent)))
        (error 'session-format-error
               :message "released v2 header origin must be \"subagent\""))
      (let ((header (append (list :version 2
                                  :id (getf record :id)
                                  :created-at created-at)
                            (when (%member-present-p record :cwd)
                              (list :cwd (getf record :cwd)))
                            (when (%member-present-p record :parent-session)
                              (list :parent-session (getf record :parent-session)))
                            (list :is-seeded seeded)
                            (when (%member-present-p record :origin)
                              (list :origin (getf record :origin)))
                            (list :delegation-depth delegation-depth)
                            (when (%member-present-p record :agent-preset)
                              (list :agent-preset (getf record :agent-preset))))))
        (assert-released-v2-header header)
        header))))

;;; ---------------------------------------------------------------------------
;;; The rows
;;; ---------------------------------------------------------------------------

(defun decode-event (value row-index)
  "Decode one released-v2 event row.

A row that carries `sourceEventSeqs' gets its ranges flattened into the exact
sequence numbers they stand for, on a copy of the row so the caller's own value
is left as it was read."
  (let* ((label (format nil "released v2 row ~d" row-index))
         (record (%json-record value label)))
    (let ((missing (loop for key in +row-required+
                         unless (%member-present-p record key) return key)))
      (when missing
        (error 'session-format-error
               :message (format nil "~a lacks required field ~a" label (%member-name missing)))))
    (let ((unexpected (loop for tail on record by #'cddr
                            for key = (car tail)
                            unless (member key +row-keys+ :test #'eq)
                              return key)))
      (when unexpected
        (error 'session-format-error
               :message (format nil "~a has unexpected field ~a" label (%member-name unexpected)))))
    (unless (keywordp (getf record :type))
      (error 'session-format-error
             :message (format nil "~a type must be a string" label)))
    (session-format-safe-integer (getf record :time) (format nil "~a time" label))
    (when (and (%member-present-p record :ignorable)
               (not (eq (getf record :ignorable) t)))
      (error 'session-format-error
             :message (format nil "~a ignorable must be true when present" label)))
    (if (not (%member-present-p record :source-event-seqs))
        record
        (let* ((seq (session-format-count (getf record :seq)
                                          (format nil "~a seq" label)))
               (copy (copy-list record)))
          (setf (getf copy :source-event-seqs)
                (decode-seq-ranges (getf record :source-event-seqs) seq))
          copy))))

(defun create-decoder (header-value recovery)
  "Build the stateful row decoder for one released-v2 restore."
  (let* ((header (decode-physical-header header-value))
         (recoverable (eq recovery :recoverable))
         (row-index 0)
         (event-count 0)
         (inherited-event-count nil)
         (issue nil))
    (labels ((recover (condition)
               "Retain CONDITION as the first issue, or signal it when strict."
               (if recoverable
                   (progn (unless issue (setf issue condition)) t)
                   (error condition)))
             (decode-row (value context)
               "Decode one physical row and settle what it stands for."
               (let ((current-row row-index))
                 (incf row-index)
                 (let ((event nil))
                   (handler-case
                       (setf event (decode-event value current-row))
                     (session-format-error (condition)
                       (recover condition)
                       (return-from decode-row nil))
                     (error (condition)
                       (recover (make-condition
                                 'session-format-error
                                 :message (format nil "released v2 row ~d is malformed"
                                                  current-row)
                                 :cause condition))
                       (return-from decode-row nil)))
                   (when issue
                     (when (eq (getf event :type) :turn/end)
                       (error issue))
                     (return-from decode-row nil))
                   (unless (eql (getf event :seq) event-count)
                     (let ((gap (make-condition
                                 'session-format-error
                                 :message (format nil "released v2 row ~d has seq gap (expected ~d, got ~a)"
                                                  current-row event-count
                                                  (%render (getf event :seq))))))
                       (unless recoverable (error gap))
                       (setf issue gap)
                       (when (eq (getf event :type) :turn/end)
                         (error gap))
                       (return-from decode-row nil)))
                   (incf event-count)
                   (when (eq (getf event :type) :session/end-seed)
                     (let ((data (%json-record
                                  (getf event :data)
                                  (format nil "session/end-seed ~a data"
                                          (%render (getf event :seq))))))
                       (when (and (%member-present-p data :inherited)
                                  (eq (getf data :inherited) t))
                         (setf inherited-event-count (getf event :seq)))))
                   (emit-event context event))))
             (finish (context)
               "Refuse a lineage marker the rows never carried, and answer the cut."
               (declare (ignore context))
               (when (and (eq (getf header :is-seeded) t)
                          (null inherited-event-count))
                 (error 'session-format-error
                        :message "released v2 seeded Session lacks an inherited end-seed marker"))
               (when (and (not (eq (getf header :is-seeded) t)) inherited-event-count)
                 (error 'session-format-error
                        :message "released v2 unseeded Session contains an inherited end-seed marker"))
               (or inherited-event-count 0)))
      (make-session-format-artifact-decoder
       :header header
       :header-inherited-event-count nil
       :decode-row #'decode-row
       :finish #'finish))))

;;; ---------------------------------------------------------------------------
;;; The writer
;;; ---------------------------------------------------------------------------

(defun encode-header (header inherited-event-count)
  "Encode one released-v2 logical header as its physical record."
  (assert-released-v2-header header)
  (let ((cut (session-format-count inherited-event-count
                                   "format v2 inherited event count")))
    (unless (or (eq (getf header :is-seeded) t) (zerop cut))
      (error 'session-format-error
             :message "unseeded format v2 Session has inherited events"))
    (append (list :type :session
                  :version 2
                  :id (getf header :id)
                  :created-at (getf header :created-at))
            (when (%member-present-p header :cwd)
              (list :cwd (getf header :cwd)))
            (when (%member-present-p header :parent-session)
              (list :parent-session (getf header :parent-session)))
            (list :is-seeded (getf header :is-seeded))
            (when (%member-present-p header :origin)
              (list :origin (getf header :origin)))
            (list :delegation-depth (getf header :delegation-depth))
            (when (%member-present-p header :agent-preset)
              (list :agent-preset (getf header :agent-preset))))))

(defun encode-source-event-ranges (event)
  "Encode one released-v2 event, compacting its source-event references."
  (if (not (%member-present-p event :source-event-seqs))
      event
      (let ((copy (copy-list event)))
        (setf (getf copy :source-event-seqs)
              (encode-seq-ranges (getf event :source-event-seqs)))
        copy)))

;;; ---------------------------------------------------------------------------
;;; The reference ranges
;;; ---------------------------------------------------------------------------

(defun decode-seq-ranges (value max-entries)
  "Flatten a released `sourceEventSeqs' list into exact sequence numbers.

A member is either one sequence number or a `[start, end]' pair standing for
every number in the closed range.  MAX-ENTRIES is the number of events before
this one, which bounds the whole list.  When the list contains a range the
flattened numbers must be strictly increasing."
  (unless (%array-p value)
    (error 'session-format-error :message "sourceEventSeqs must be an array"))
  (let ((output (make-array 0 :adjustable t :fill-pointer 0))
        (has-range nil))
    (loop for index from 0 below (length value)
          for entry = (aref value index)
          do (if (not (%array-p entry))
                 (vector-push-extend (session-format-count entry "sourceEventSeqs member")
                                     output)
                 (progn
                   (unless (= (length entry) 2)
                     (error 'session-format-error
                            :message "sourceEventSeqs range must be a [start, end] pair"))
                   (let ((start (session-format-count (aref entry 0)
                                                      "sourceEventSeqs range start"))
                         (end (session-format-count (aref entry 1)
                                                    "sourceEventSeqs range end")))
                     (when (or (> start end)
                               (>= end max-entries)
                               (> (+ (- end start) 1)
                                  (- max-entries (fill-pointer output))))
                       (error 'session-format-error
                              :message "sourceEventSeqs range exceeds its event seq"))
                     (loop for current from start to end
                           do (vector-push-extend current output))
                     (setf has-range t)))))
    (let ((seen (make-hash-table :test #'eql)))
      (loop for source across output
            do (when (or (>= source max-entries) (gethash source seen))
                 (error 'session-format-error
                        :message "sourceEventSeqs ranges must contain unique earlier seqs"))
               (setf (gethash source seen) t)))
    (when (and has-range
               (loop for index from 1 below (length output)
                     thereis (<= (aref output index) (aref output (1- index)))))
      (error 'session-format-error
             :message "sourceEventSeqs ranges must be strictly increasing"))
    (subseq output 0)))

(defun encode-seq-ranges (values)
  "Compact a strictly increasing source-sequence list into scalar and pair members.

A run of three or more consecutive numbers becomes one `[start, end]' pair; a run
of one or two stays as its own numbers.  A list that is not strictly increasing
is stored verbatim rather than refused, which is what lets this reader preserve a
legacy order the current backend reader alone can still consume."
  (if (loop for index from 1 below (length values)
            thereis (<= (aref values index) (aref values (1- index))))
      (subseq values 0)
      (let ((output (make-array 0 :adjustable t :fill-pointer 0))
            (index 0))
        (loop while (< index (length values))
              do (let* ((start (aref values index))
                        (end start))
                   (loop while (and (< (1+ index) (length values))
                                    (= (aref values (1+ index)) (1+ end)))
                         do (incf index) (incf end))
                   (vector-push-extend (if (>= (- end start) 2)
                                           (vector start end)
                                           start)
                                       output)
                   (when (= (- end start) 1)
                     (vector-push-extend end output))
                   (incf index)))
        (subseq output 0))))

;;; ---------------------------------------------------------------------------
;;; The frozen codec and encoder
;;; ---------------------------------------------------------------------------

(defparameter released-v2-session-format-codec
  (make-session-format-codec
   :version 2
   :decode-header #'decode-physical-header
   :create-decoder #'create-decoder)
  "Frozen physical JSON codec for the released v2 layout.")

(defparameter released-v2-session-format-encoder
  (make-session-format-current-encoder
   :encode-header #'encode-header
   :encode-event #'encode-source-event-ranges)
  "Frozen physical record encoder for the released v2 layout.")
