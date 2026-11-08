;;;; region.lisp --- surface retention selection and the compaction transaction
;;;;
;;;; Port of `compaction-basic/src/region.ts'.  Selection and validation are
;;;; read-only; the durable `compaction/start' marker is appended synchronously
;;;; adjacent to the validation, so it is the compaction lock before
;;;; summarization yields.  Every later failure makes exactly one `compaction/end'
;;;; attempt, and a failed close deliberately leaves the unmatched start
;;;; detectable.  Both edges of a forced region are tool-pairing balanced.
;;;;
;;;; Shapes:
;;;;
;;;;   dependencies   (:meter METER :summarize FUNCTION :recover FUNCTION)
;;;;   one selection  (:start N :end N :start-idx N :end-idx N
;;;;                    :shadowed-seqs #(SEQ ...))
;;;;   one prepared   the selection plus :measurement :selected-nodes
;;;;                    :shadowed-token-count :shadowed-route-token-count :input
;;;;   one options    (:owner :current-turn | NIL
;;;;                    :stability :whole-surface | :selected-span
;;;;                    [:flush FUNCTION] [:source-command-id TEXT])
;;;;
;;;; `:summarize FUNCTION' takes `(INPUT AGENT SIGNAL)' and answers a summary
;;;; result; `:recover FUNCTION' takes `(CONDITION AGENT SOURCE-EVENT-SEQS SIGNAL)'
;;;; and answers whether progress was made.  Both are the original's
;;;; `RegionDependencies' members, made explicit here because a synchronous port
;;;; has no closure to hide them in and the meter is a substituted seam.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no asynchrony
;;;;     `await summarizeCompaction(...)' and `await options.flush()' are direct
;;;;     calls; cancellation is the explicit optional signal, whose reason is
;;;;     rethrown by %THROW-IF-ABORTED (the reading EIKONAL.HARNESS.SHELL.TOOL-BASH-PERSISTENT
;;;;     takes).
;;;;   A failure is an ordinary condition, not a `TransactionFailure' record
;;;;     The original wraps `{ error, stage }'.  The same record is a plist here
;;;;     (`:error CONDITION :stage KEYWORD'), and a non-Error rejection becomes a
;;;;     condition whose report is the original's `errorChain'.
;;;;   `instanceof SurfaceChangedError' is a TYPEP test
;;;;     The manual-failure classifier distinguishes a changed span from a
;;;;     summarizer or shrink failure by the condition's class.
;;;;   The meter is an explicit seam
;;;;     `dependencies.meter.measure/estimateMessage' go through the token-meter
;;;;     seam (see meter.lisp); `isDeepStrictEqual' is DEEP-EQUAL-JSON, which
;;;;     ignores plist key order but compares numbers with EQL.
;;;;   Random identity comes from EIKONAL.HARNESS.UTIL.CRYPTO
;;;;     `randomUUID' is RANDOM-UUID; the brand is not ported, so the id is a
;;;;     plain string.

(in-package #:eikonal.harness.compaction.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has aborted, or answer NIL.

The original's `signal?.throwIfAborted()' with an absent signal is a no-op, which
is what a NIL SIGNAL answers here."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

(defun %error-text (value)
  "The durable diagnostic for VALUE, the original's `errorChain(error)'."
  (if (typep value 'condition)
      (error-chain value)
      (princ-to-string value)))

;;; ---------------------------------------------------------------------------
;;; System head and range selection
;;; ---------------------------------------------------------------------------

(defun system-head (session head-seq)
  "The `system/message' holding surface node 0, or NIL without one.

SESSION supplies the log behind the current surface and HEAD-SEQ the sequence at
surface node 0 of a non-empty surface."
  (let ((head (session-at session head-seq :decode nil)))
    (and head (eq (event-type head) :system/message) head)))

(defun select-compactable-range (session measurement retain-tokens)
  "Resolve the next range to compact, or NIL when none is safe and useful.

SESSION supplies the authoritative current surface, MEASUREMENT the unified
pressure and surface measurement, and RETAIN-TOKENS the minimum recent tail to
keep verbatim.  The range starts at the first non-system surface node and never
splits an assistant tool-call/result pair.  Signals when MEASUREMENT is not the
current surface's pricing."
  (let ((priced (token-measurement-nodes measurement)))
    (when (zerop (length priced))
      (return-from select-compactable-range nil))
    (let* ((nodes (surface-manager-nodes (session-surface session)))
           (count (length priced)))
      (unless (and (= (length nodes) count)
                   (loop for index from 0 below count
                         always (eql (aref nodes index) (token-measurement-node-seq (aref priced index)))))
        (error 'region-surface-mismatch-error))
      (let ((first-idx (if (system-head session (aref nodes 0)) 1 0))
            (keep-from (length priced))
            (accumulated 0))
        (loop for index from (1- (length priced)) downto 0
              do (incf accumulated (token-measurement-node-tokens (aref priced index)))
                 (setf keep-from index)
                 (when (>= accumulated retain-tokens) (return)))
        (when (<= keep-from first-idx)
          (return-from select-compactable-range nil))
        (loop while (> keep-from first-idx)
              do (if (tool-pairing-balanced-before session (aref nodes keep-from))
                     (return)
                     (decf keep-from)))
        (when (<= keep-from first-idx)
          (return-from select-compactable-range nil))
        (list :start (aref nodes first-idx)
              :end (aref nodes (1- keep-from)))))))

;;; ---------------------------------------------------------------------------
;;; The entry state and the durable lock
;;; ---------------------------------------------------------------------------

(defun inspect-compaction-entry-state (session)
  "Inspect open-turn, unmatched-compaction, and latest seed-boundary state.

Answers `(:OPEN-TURN N|NIL :UNMATCHED-COMPACTION-START EVENT|NIL
:LATEST-END-SEED-SEQ N|NIL)'."
  (let ((open-turn nil) (open-turn-known nil)
        (unmatched nil) (compaction-known nil)
        (latest-end-seed nil))
    (loop for seq from (1- (session-next-seq session)) downto 0
          do (let ((event (session-at session seq :decode nil)))
               (when (and (null latest-end-seed) (eq (event-type event) :session/end-seed))
                 (setf latest-end-seed seq))
               (unless compaction-known
                 (cond ((eq (event-type event) :compaction/start)
                        (setf unmatched event compaction-known t))
                       ((eq (event-type event) :compaction/end)
                        (setf compaction-known t))))
               (unless open-turn-known
                 (cond ((eq (event-type event) :turn/start)
                        (setf open-turn (turn-start-event-turn event)
                              open-turn-known t))
                       ((eq (event-type event) :turn/end)
                        (setf open-turn-known t))))
               (when (and open-turn-known compaction-known latest-end-seed)
                 (return))))
    (list :open-turn open-turn
          :unmatched-compaction-start unmatched
          :latest-end-seed-seq latest-end-seed)))

(defun assert-compaction-inactive (unmatched-compaction-start latest-end-seed-seq stage)
  "Refuse a durable unmatched compaction marker unless a later seed boundary
proves that its owner belongs to an earlier session lifecycle."
  (when (or (null unmatched-compaction-start)
            (and latest-end-seed-seq
                 (> latest-end-seed-seq (event-seq unmatched-compaction-start))))
    (return-from assert-compaction-inactive nil))
  (error 'manual-compaction-error
         :code :busy
         :message (format nil "~a: compaction already in progress; the session compaction lock is already active"
                          stage)))

(defun assert-no-active-compaction (session stage)
  "Recheck the durable compaction lock after an asynchronous policy decision."
  (let ((entry-state (inspect-compaction-entry-state session)))
    (assert-compaction-inactive (getf entry-state :unmatched-compaction-start)
                                (getf entry-state :latest-end-seed-seq)
                                stage)))

;;; ---------------------------------------------------------------------------
;;; Validating and preparing one span
;;; ---------------------------------------------------------------------------

(defun validate-surface-region (session start end)
  "Validate one requested surface-position span before any asynchronous work.

Both edges must be balanced so assistant tool calls remain paired with their
results.  Answers a selection plist."
  (let* ((nodes (surface-manager-nodes (session-surface session)))
         (start-idx (position start nodes))
         (end-idx (position end nodes)))
    (when (null start-idx)
      (error 'region-start-not-found-error :start start))
    (when (null end-idx)
      (error 'region-end-not-found-error :end end))
    (when (> start-idx end-idx)
      (error 'region-reversed-range-error
             :start start :start-index start-idx
             :end end :end-index end-idx))
    (unless (tool-pairing-balanced-before session (aref nodes start-idx))
      (error 'region-unbalanced-start-error :start start))
    (unless (tool-pairing-balanced-after session (aref nodes end-idx))
      (error 'region-unbalanced-end-error :end end))
    (list :start start :end end
          :start-idx start-idx :end-idx end-idx
          :shadowed-seqs (subseq nodes start-idx (1+ end-idx)))))

(defun prepare-compaction (dependencies session selection)
  "Snapshot pricing and replay input for a validated surface range."
  (let* ((measurement (token-meter-measure (getf dependencies :meter) session))
         (all-nodes (token-measurement-nodes measurement))
         (start-idx (getf selection :start-idx))
         (end-idx (getf selection :end-idx))
         (selected (subseq all-nodes start-idx (1+ end-idx)))
         (shadowed (getf selection :shadowed-seqs)))
    (unless (and (= (length selected) (length shadowed))
                 (loop for index from 0 below (length selected)
                       always (eql (token-measurement-node-seq (aref selected index))
                                   (aref shadowed index))))
      (error 'region-surface-changed-error
             :message "compaction: selected surface changed before summarization began"))
    (append selection
            (list :measurement measurement
                  :selected-nodes selected
                  :shadowed-token-count
                  (loop for node across selected
                        sum (token-measurement-node-heuristic-tokens node))
                  :shadowed-route-token-count
                  (loop for node across selected
                        sum (token-measurement-node-tokens node))
                  :input (build-summarization-input session shadowed)))))

;;; ---------------------------------------------------------------------------
;;; Stability checks
;;; ---------------------------------------------------------------------------

(defun assert-whole-surface-unchanged (dependencies session prepared)
  "Reject a summary prepared against any earlier surface generation."
  (let ((current (token-meter-measure (getf dependencies :meter) session)))
    (unless (deep-equal-json (token-measurement-nodes current)
                             (token-measurement-nodes (getf prepared :measurement)))
      (error 'region-surface-changed-error
             :message "compaction: session surface changed during summarization"))))

(defun assert-selected-span-stable (dependencies session prepared)
  "Require only that the selected span remain the same valid replacement target.

Nodes added outside it remain visible and do not invalidate the summary."
  (let ((current (handler-case
                     (validate-surface-region session
                                              (getf prepared :start)
                                              (getf prepared :end))
                   (error ()
                     (error 'region-surface-changed-error
                            :message "compaction: the selected span is no longer a valid replacement target")))))
    (unless (deep-equal-json (getf current :shadowed-seqs) (getf prepared :shadowed-seqs))
      (error 'region-surface-changed-error
             :message "compaction: the selected span changed during summarization"))
    (let* ((measurement (token-meter-measure (getf dependencies :meter) session))
           (measured (subseq (token-measurement-nodes measurement)
                             (getf current :start-idx)
                             (1+ (getf current :end-idx)))))
      (unless (deep-equal-json measured (getf prepared :selected-nodes))
        (error 'region-surface-changed-error
               :message "compaction: the selected span was rewritten during summarization")))))

;;; ---------------------------------------------------------------------------
;;; Summarizing and committing
;;; ---------------------------------------------------------------------------

(defun summarize-compaction (dependencies prepared agent compaction-identity
                             source-command-id assert-stable signal)
  "Run the summarizer, recovering once per recoverable failure, then frame it."
  (let ((summary-result nil))
    (loop
      (%throw-if-aborted signal)
      (handler-case
          (progn
            (setf summary-result
                  (funcall (getf dependencies :summarize)
                           (getf prepared :input) agent signal))
            (return))
        (error (condition)
          (if (and signal (abort-signal-aborted-p signal))
              (error condition)
              (progn
                (funcall assert-stable dependencies (agent-session agent) prepared)
                (unless (funcall (getf dependencies :recover) condition agent
                                 (getf prepared :shadowed-seqs) signal)
                  (error condition))
                (setf prepared
                      (prepare-compaction
                       dependencies (agent-session agent)
                       (validate-surface-region (agent-session agent)
                                                (getf prepared :start)
                                                (getf prepared :end)))))))))
    (let* ((checkpoint-message
             (create-user-message
              (frame-summary (getf summary-result :summary))
              (compact-checkpoint-source compaction-identity source-command-id)))
           (framed (token-meter-estimate-message (getf dependencies :meter)
                                                 checkpoint-message))
           (shadowed (getf prepared :shadowed-route-token-count)))
      (when (>= framed shadowed)
        (error 'region-summary-not-smaller-error
               :framed-tokens framed :shadowed-tokens shadowed))
      (append prepared summary-result
              (list :checkpoint-message checkpoint-message)))))

(defun commit-compaction-body (session start-event summarized)
  "Append one completed summary record and replacement body without yielding."
  (let* ((start (getf summarized :start))
         (end (getf summarized :end))
         (shadowed-seqs (getf summarized :shadowed-seqs))
         (shadowed-token-count (getf summarized :shadowed-token-count))
         (start-data (event-data start-event))
         (source-command-id (getf start-data :source-command-id))
         (call-record (cond ((eq (getf summarized :llm-stream-call) t)
                             (list :raw-output (getf summarized :raw-output)
                                   :llm-stream-call t))
                            ((getf summarized :raw-output)
                             (list :raw-output (getf summarized :raw-output)))
                            (t '())))
         (summary-event
           (session-append
            session :compaction/summary
            (append (list :compaction-id (getf start-data :compaction-id))
                    (when source-command-id (list :source-command-id source-command-id))
                    (list :summary (getf summarized :summary))
                    call-record
                    (list :shadowed-range (list :start start :end end)
                          :shadowed-seqs shadowed-seqs
                          :shadowed-token-count shadowed-token-count
                          :provider (getf summarized :provider)
                          :model (getf summarized :model))
                    (when (getf summarized :max-tokens)
                      (list :max-tokens (getf summarized :max-tokens)))
                    (when (getf summarized :usage)
                      (list :usage (getf summarized :usage)))))))
    (session-append session :user/message
                    (getf summarized :checkpoint-message)
                    :surface-op (make-replace-surface-op start end)
                    :source-event-seqs (concatenate 'vector
                                                    (vector (event-seq start-event)
                                                            (event-seq summary-event))
                                                    (coerce shadowed-seqs 'vector)))
    (append (list :compaction-id (getf start-data :compaction-id))
            (when source-command-id (list :source-command-id source-command-id))
            (list :start-seq (event-seq start-event)
                  :summary-seq (event-seq summary-event)
                  :summary (getf summarized :summary)
                  :shadowed-range (list :start start :end end)
                  :shadowed-seqs shadowed-seqs
                  :shadowed-token-count shadowed-token-count))))

(defun complete-compaction (pending end-event)
  "Attach the successfully appended close event to a pending result."
  (append pending (list :end-seq (event-seq end-event))))

(defun throw-manual-failure (failure)
  "Classify one closed manual attempt without weakening cancellation precedence."
  (let ((stage (getf failure :stage))
        (condition (getf failure :error)))
    (cond
      ((eq stage :commit)
       (error 'manual-compaction-error
              :code :commit
              :message "manual compaction did not commit cleanly"))
      ((typep condition 'region-surface-changed-error)
       (error 'manual-compaction-error
              :code :changed
              :message "the compacted history changed during manual compaction"))
      (t
       (error 'manual-compaction-error
              :code :summary
              :message "manual compaction could not produce a smaller summary")))))

;;; ---------------------------------------------------------------------------
;;; Replaying the conversation prefix
;;; ---------------------------------------------------------------------------

(defun build-summarization-input (session shadowed-seqs)
  "Reconstruct the last routed request's cacheable prefix for the shadowed region.

The header's tool schemas, then the system head (when present), then the region's
own derived messages in surface order.  A surface without a system head, or whose
head projects to no message, contributes no leading system message."
  (let* ((header (session-request-header session))
         (nodes (surface-manager-nodes (session-surface session)))
         (head (and (plusp (length nodes)) (system-head session (aref nodes 0))))
         (system (and head (session-derive-event-message session head)))
         (region (coerce (remove nil
                                 (loop for seq across shadowed-seqs
                                       collect (session-derive-event-message
                                                session (session-at session seq :decode nil))))
                         'vector))
         (messages (if system (concatenate 'vector (vector system) region) region))
         (tools (getf header :tools)))
    (append (when tools (list :tools tools))
            (list :messages messages))))

;;; ---------------------------------------------------------------------------
;;; The transaction
;;; ---------------------------------------------------------------------------

(defun compact-surface-region (dependencies session start end agent options
                               &optional signal)
  "Run the single compaction transaction over one selected positional span.

DEPENDENCIES is the conversation meter and the summarizer/recover hooks, SESSION
the session whose surface is mutated, START and END the inclusive surface-node
seqs, AGENT the summarizer's owner, OPTIONS the bracket owner, stability rule, and
optional durability checkpoint, and SIGNAL the optional cancellation.  Answers the
successful durable compaction result."
  (when (null (getf options :owner)) (%throw-if-aborted signal))
  (let* ((selection (validate-surface-region session start end))
         (entry-state (inspect-compaction-entry-state session))
         (owner-spec (getf options :owner)))
    (assert-compaction-inactive (getf entry-state :unmatched-compaction-start)
                                (getf entry-state :latest-end-seed-seq)
                                "compaction")
    (let ((owner (if (null owner-spec)
                     (if (getf entry-state :open-turn)
                         (error 'manual-compaction-error
                                :code :busy
                                :message "manual compaction: the session already has an open turn")
                         nil)
                     (if (null (getf entry-state :open-turn))
                         (error 'region-no-open-turn-error)
                         (getf entry-state :open-turn)))))
      (let* ((compaction-identity (compaction-id (eikonal.harness.util.crypto:random-uuid)))
             (lifecycle (append (list :compaction-id compaction-identity)
                                (when (getf options :source-command-id)
                                  (list :source-command-id (getf options :source-command-id)))
                                (list :turn owner)))
             (start-event (session-append session :compaction/start lifecycle))
             (assert-stable (if (eq (getf options :stability) :whole-surface)
                                #'assert-whole-surface-unchanged
                                #'assert-selected-span-stable))
             (failure nil)
             (flush-failure nil)
             (result nil)
             (closed nil)
             (closing nil)
             (stage :summary))
        (handler-case
            (let* ((prepared (prepare-compaction dependencies session selection))
                   (summarized (summarize-compaction dependencies prepared agent
                                                     compaction-identity
                                                     (getf options :source-command-id)
                                                     assert-stable signal)))
              (when (null owner-spec) (%throw-if-aborted signal))
              (funcall assert-stable dependencies session summarized)
              (setf stage :commit)
              (let ((pending (commit-compaction-body session start-event summarized)))
                (setf closing t)
                (let ((end-event (session-append session :compaction/end lifecycle)))
                  (setf closed t)
                  (setf result (complete-compaction pending end-event)))))
          (error (condition)
            (setf failure (list :error condition
                                :stage (if closing :commit stage)))
            (unless closing
              (setf closing t)
              (handler-case
                  (progn
                    (session-append session :compaction/end
                                    (append lifecycle
                                            (list :error (%error-text condition))))
                    (setf closed t))
                (error (close-error)
                  (setf failure (list :error close-error :stage :commit)))))))
        (when (and closed (getf options :flush))
          (handler-case (funcall (getf options :flush))
            (error (condition) (setf flush-failure condition))))
        (when (null owner-spec) (%throw-if-aborted signal))
        (when failure
          (if (null owner-spec)
              (throw-manual-failure failure)
              (error (getf failure :error))))
        (when flush-failure
          (error 'manual-compaction-error
                 :code :persistence
                 :message "manual compaction durability checkpoint failed"))
        (when (null result)
          (error 'region-no-result-error))
        result))))
