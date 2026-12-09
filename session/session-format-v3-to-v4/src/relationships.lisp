;;;; relationships.lisp --- mandatory native V4 lifecycle relationships
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/relationships.ts.
;;;;
;;;; Nine pieces of state make a V4 log interpretable: the open turn and step, the
;;;; surface the model sees, the protected system head, the open compaction, the
;;;; advertised tool calls, PTC dispatches, retry chains, commands, and the
;;;; compactions an inherited `session/end-seed' left open.  ACCEPT walks one
;;;; artifact and refuses the first event that contradicts that state; nothing is
;;;; rewritten, so a caller can validate the same artifact twice.
;;;;
;;;; Differences from the original:
;;;;
;;;;   State is one structure with hash tables and a vector surface
;;;;     `Relationships' is a class with maps and arrays; here it is a structure
;;;;     whose surface is an adjustable vector (so `splice' is a rebuild) and whose
;;;;     sets are EQL/EQUAL hash tables.
;;;;   `isDeepStrictEqual' is EIKONAL.HARNESS.UTIL.VALUES:DEEP-EQUAL-JSON
;;;;     The two places that compare structures — a PTC dispatch's payload and a
;;;;     shadowed surface span — use the port's JSON comparison, which compares
;;;;     general vectors element-wise.
;;;;   Members are kebab keywords
;;;;     `rootCallId' is :ROOT-CALL-ID, `subCallId' is :SUB-CALL-ID, and the
;;;;     surface operation's `startSeq' is :START-SEQ.
;;;;   `findLast' is a reverse loop and `JSON.stringify([id, attempt])' is a list
;;;;     key in an EQUAL table, which is the same pair.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +surface-types+
    '(:system/message :user/message :developer/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The event types that extend or replace the current surface span.")

(alexandria:define-constant +step-event-types+ '(:system/message :developer/message :assistant/attempt)
  :test #'equalp)

(alexandria:define-constant +relationship-types+ '(:system/message :user/message :developer/message :assistant/message :tool/result
    :assistant/attempt :turn/start :turn/end :step/start :step/end
    :tool/call :request/header :request/context
    :tool/ptc-dispatch-start :tool/ptc-dispatch
    :llm/retry :llm/retry-started
    :session/title :session/title-llm-request
    :command/run :command/done
    :compaction/start :compaction/summary :compaction/end :compaction/prune
    :session/end-seed)
  :test #'equalp)

(alexandria:define-constant +not-started-text+ "The tool call was interrupted before the Harness recorded it as started. Retry it if it is still needed."
  :test #'equalp
  :documentation "The exact text an interrupted-turn not-started result must carry.")

;;; ---------------------------------------------------------------------------
;;; State
;;; ---------------------------------------------------------------------------

(defstruct (relationship-tool (:constructor make-relationship-tool (name arguments)))
  name arguments (started nil))

(defstruct (relationship-compaction (:constructor make-relationship-compaction
                                                 (id command turn seq)))
  id command turn seq (summarized nil))

(defstruct (relationship-dispatch (:constructor make-relationship-dispatch (data)))
  data (settled nil))

(defstruct (relationship-state (:constructor %make-relationship-state (artifact known)))
  artifact known
  (events (%field artifact :events))
  (turn nil)
  (step nil)
  (next-turn 1)
  (next-step 1)
  (provider nil)
  (surface (make-array 0 :adjustable t :fill-pointer 0))
  (protected-head nil)
  (compaction nil)
  (tools (make-hash-table :test #'equal))
  (dispatches (make-hash-table :test #'equal))
  (retries '())
  (started-retries (make-hash-table :test #'equal))
  (commands (make-hash-table :test #'equal))
  (orphan-compactions (make-hash-table :test #'eql)))

;;; ---------------------------------------------------------------------------
;;; Readers with the original's sentences
;;; ---------------------------------------------------------------------------

(defun %rel-record (value subject)
  "VALUE admitted as an object, naming SUBJECT."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a requires an object" subject)))
  value)

(defun %rel-text (value subject)
  "VALUE admitted as a nonempty string, naming SUBJECT."
  (unless (and (stringp value) (plusp (length value)))
    (error 'session-format-error
           :message (format nil "~a requires a nonempty string" subject)))
  value)

(defun %rel-array (value subject)
  "VALUE admitted as an array, naming SUBJECT."
  (unless (%array-p value)
    (error 'session-format-error
           :message (format nil "~a requires an array" subject)))
  value)

(defun %rel-earlier (value seq subject)
  "VALUE admitted as an event position earlier than SEQ."
  (let ((position (session-format-count value subject)))
    (when (>= position seq)
      (error 'session-format-error
             :message (format nil "~a must name an earlier event" subject)))
    position))

(defun %rel-refuse (message)
  (error 'session-format-error :message message))

;;; ---------------------------------------------------------------------------
;;; Small state transitions
;;; ---------------------------------------------------------------------------

(defun %require-turn (state type)
  (when (null (relationship-state-turn state))
    (%rel-refuse (format nil "~a is outside an open turn" (%type-text type)))))

(defun %require-step (state event data)
  (let ((turn (relationship-state-turn state))
        (step (relationship-state-step state)))
    (unless (and turn step
                 (eql (%field data :turn) turn)
                 (eql (%field data :step) step))
      (%rel-refuse (format nil "~a does not match an open turn and step"
                           (%type-text (%field event :type)))))))

(defun %close-tools (state type)
  (when (plusp (hash-table-count (relationship-state-tools state)))
    (let ((first nil))
      (maphash (lambda (id value) (declare (ignore value))
                 (unless first (setf first id)))
               (relationship-state-tools state))
      (%rel-refuse (format nil "~a leaves unresolved tool call ~a"
                           (%type-text type) first))))
  (clrhash (relationship-state-tools state)))

(defun %surface-position (state seq)
  (position seq (relationship-state-surface state)))

(defun %surface-includes-p (state seq)
  (not (null (%surface-position state seq))))

(defun %surface-replace (state first through with)
  "Replace STATE's surface slice [FIRST, THROUGH] with WITH."
  (let* ((surface (relationship-state-surface state))
         (prefix (subseq surface 0 first))
         (suffix (subseq surface (1+ through)))
         (rebuilt (make-array (+ (length prefix) 1 (length suffix))
                              :adjustable t :fill-pointer 0)))
    (loop for seq across prefix do (vector-push seq rebuilt))
    (vector-push with rebuilt)
    (loop for seq across suffix do (vector-push seq rebuilt))
    (setf (relationship-state-surface state) rebuilt)))

;;; ---------------------------------------------------------------------------
;;; Surface folding
;;; ---------------------------------------------------------------------------

(defun %fold-surface (state event)
  (let ((type (%field event :type)))
    (when (member type +surface-types+ :test #'eq)
      (let ((surface (relationship-state-surface state)))
        (when (and (eq type :system/message)
                   (plusp (length surface))
                   (null (relationship-state-protected-head state)))
          (%rel-refuse "system/message requires a protected first surface head"))
        (if (eq (%field event :surface-op) :append)
            (progn
              (when (and (eq type :system/message) (zerop (length surface)))
                (setf (relationship-state-protected-head state) (%field event :seq)))
              (vector-push-extend (%field event :seq) surface))
            (let* ((operation (%rel-record (%field event :surface-op)
                                           (format nil "~a surfaceOp" (%type-text type))))
                   (start (%rel-earlier (%field operation :start-seq)
                                        (%field event :seq) "replacement start"))
                   (end (%rel-earlier (%field operation :end-seq)
                                      (%field event :seq) "replacement end"))
                   (first (%surface-position state start))
                   (last (%surface-position state end)))
              (when (or (null first) (null last) (< last first))
                (%rel-refuse (format nil "~a replacement range is not on the current surface"
                                     (%type-text type))))
              (let* ((removed (subseq surface first (1+ last)))
                     (sources (%rel-array (%field event :source-event-seqs)
                                          "replacement sourceEventSeqs")))
                (loop for seq across removed
                      do (unless (find seq sources :test #'eql)
                           (%rel-refuse
                            "replacement sourceEventSeqs omit a shadowed surface node")))
                (when (and (relationship-state-protected-head state)
                           (find (relationship-state-protected-head state) removed
                                 :test #'eql))
                  (unless (and (eq type :system/message) (= 1 (length removed)))
                    (%rel-refuse "surface replacement cannot shadow the protected system head"))
                  (setf (relationship-state-protected-head state) (%field event :seq)))
                (%surface-replace state first last (%field event :seq)))))))))

;;; ---------------------------------------------------------------------------
;;; Tools
;;; ---------------------------------------------------------------------------

(defun %string-prefix-p (prefix text)
  "Whether TEXT begins with PREFIX."
  (and (>= (length text) (length prefix))
       (string= prefix (subseq text 0 (length prefix)))))

(defun %not-started-repair-p (event data message call-id)
  "Whether EVENT/DATA/MESSAGE are the exact not-started repair for CALL-ID."
  (let ((error (%rel-record (%field data :error) "not-started error")))
    (and (equal (%field error :name) "ToolNotStartedError")
         (equal (%field error :code) "TOOL_NOT_STARTED")
         (eq (%field message :is-error) t)
         (not (%member-present-p event :source-event-seqs))
         (let* ((id (%rel-text (%field message :id) "not-started message id"))
                (prefix (format nil "interrupted-tool-result-~a-" call-id)))
           (if (%string-prefix-p (format nil "forked-tool-result-~a-" call-id) id)
               t
               (let ((suffix (and (>= (length id) (length prefix))
                                  (subseq id (length prefix)))))
                 (and (%string-prefix-p prefix id)
                      (%all-digits-p suffix)
                      (<= (parse-integer suffix) 9007199254740991)
                      (= 1 (length (%rel-array (%field message :content)
                                               "not-started content")))
                      (let ((block (aref (%field message :content) 0)))
                        (and (is-session-format-json-object block)
                             (eq (%type-tag (%field block :type) "block type") :text)
                             (equal (%field block :text) +not-started-text+))))))))))

(defun %fold-tool (state event data)
  (when (and (eq (%field event :type) :tool/result)
             (not (eq (%field event :surface-op) :append)))
    (%require-turn state (%field event :type))
    (return-from %fold-tool nil))
  (%require-step state event data)
  (if (eq (%field event :type) :assistant/message)
      (let* ((message (%rel-record (%field data :message) "assistant message"))
             (content (%rel-array (%field message :content) "assistant content")))
        (loop for index below (length content)
              for value = (aref content index)
              do (let ((block (%rel-record value "assistant content block")))
                   (when (eq (%type-tag (%field block :type) "assistant block type")
                             :tool-call)
                     (let ((id (%rel-text (%field block :id) "tool call id")))
                       (when (gethash id (relationship-state-tools state))
                         (%rel-refuse
                          (format nil "assistant/message repeats advertised tool call ~a" id)))
                       (setf (gethash id (relationship-state-tools state))
                             (make-relationship-tool (%field block :name)
                                                     (%field block :arguments))))))))
      (let* ((message (if (eq (%field event :type) :tool/result)
                          (%rel-record (%field data :message) "tool result message")
                          nil))
             (id (%rel-text (if message
                                (%field message :tool-call-id)
                                (%field data :call-id))
                            "tool call id"))
             (pending (gethash id (relationship-state-tools state))))
        (unless pending
          (%rel-refuse (format nil "~a ~a has no advertised tool lifecycle"
                               (%type-text (%field event :type)) id)))
        (if (null message)
            (progn
              (when (or (relationship-tool-started pending)
                        (not (equal (relationship-tool-name pending) (%field data :name)))
                        (not (deep-equal-json (relationship-tool-arguments pending)
                                              (%field data :arguments))))
                (%rel-refuse (format nil "tool/call ~a does not match one advertised tool call" id)))
              (setf (relationship-tool-started pending) t))
            (progn
              (unless (or (relationship-tool-started pending)
                          (%not-started-repair-p event data message id))
                (%rel-refuse
                 (format nil "tool/result ~a is not the exact TOOL_NOT_STARTED repair" id)))
              (remhash id (relationship-state-tools state)))))))

;;; ---------------------------------------------------------------------------
;;; PTC dispatches
;;; ---------------------------------------------------------------------------

(defun %fold-dispatch (state event data)
  (%require-turn state (%field event :type))
  (let* ((id (%rel-text (%field data :sub-call-id) "PTC subCallId"))
         (root (%rel-text (%field data :root-call-id) "PTC rootCallId"))
         (parent (%rel-text (%field data :parent-call-id) "PTC parentCallId"))
         (existing (gethash id (relationship-state-dispatches state))))
    (when (and existing
               (not (equal (%field (relationship-dispatch-data existing) :root-call-id)
                           root)))
      (%rel-refuse "PTC dispatch changes its rootCallId"))
    (when (and (not (equal parent root))
               (let ((parent-dispatch (gethash parent (relationship-state-dispatches state))))
                 (not (and parent-dispatch
                           (equal (%field (relationship-dispatch-data parent-dispatch)
                                          :root-call-id)
                                  root)))))
      (%rel-refuse "PTC parentCallId does not belong to rootCallId"))
    (if (eq (%field event :type) :tool/ptc-dispatch-start)
        (progn
          (when existing (%rel-refuse "PTC dispatch repeats subCallId"))
          (setf (gethash id (relationship-state-dispatches state))
                (make-relationship-dispatch data)))
        (progn
          (when (or (null existing) (relationship-dispatch-settled existing))
            (%rel-refuse "PTC dispatch has no unique start"))
          (let ((start-data (relationship-dispatch-data existing)))
            (dolist (key '(:root-call-id :parent-call-id :name :arguments))
              (unless (deep-equal-json (%field start-data key) (%field data key))
                (%rel-refuse "PTC dispatch does not match its start"))))
          (setf (relationship-dispatch-settled existing) t)))))

;;; ---------------------------------------------------------------------------
;;; Retries
;;; ---------------------------------------------------------------------------

(defun %find-retry (state predicate)
  (find-if predicate (relationship-state-retries state)))

(defun %find-last-retry (state predicate)
  (let ((found nil))
    (dolist (item (relationship-state-retries state) found)
      (when (funcall predicate item) (setf found item)))))

(defun %fold-retry (state event data)
  (let ((id (%rel-text (%field data :retry-id) "retryId"))
        (attempt (session-format-count (%field data :retry) "retry")))
    (if (eq (%field event :type) :llm/retry-started)
        (let ((scheduled (%find-retry
                          state (lambda (item)
                                  (and (equal (%field item :retry-id) id)
                                       (eql (%field item :retry) attempt))))))
          (unless scheduled
            (%rel-refuse "llm/retry-started pairs no prior scheduled attempt"))
          (unless (and (eql (%field scheduled :turn) (%field data :turn))
                       (eql (%field scheduled :step) (%field data :step)))
            (%rel-refuse "llm/retry-started changes scheduled coordinates"))
          (let ((key (list id attempt)))
            (when (gethash key (relationship-state-started-retries state))
              (%rel-refuse "llm/retry-started repeats one scheduled attempt"))
            (setf (gethash key (relationship-state-started-retries state)) t)))
        (let ((turn (relationship-state-turn state))
              (step (relationship-state-step state))
              (next-step (relationship-state-next-step state)))
          (when (or (null turn)
                    (not (eql (%field data :turn) turn))
                    (not (eql (%field data :step) (or step (1- next-step)))))
            (%rel-refuse "llm/retry does not match the current turn and step"))
          (unless (equal (%field data :provider) (relationship-state-provider state))
            (%rel-refuse "llm/retry provider does not match the open request/header"))
          (let ((prior (%find-last-retry
                        state (lambda (item)
                                (every (lambda (key)
                                         (equal (%field item key) (%field data key)))
                                       '(:turn :step :provider :policy-key))))))
            (let ((expected (if prior
                                (1+ (session-format-count (%field prior :retry)
                                                          "prior retry"))
                                1)))
              (unless (eql attempt expected)
                (%rel-refuse "llm/retry skips its policy attempt sequence")))
            (if (null prior)
                (when (%find-retry state
                                   (lambda (item)
                                     (equal (%field item :retry-id) id)))
                  (%rel-refuse "llm/retry must keep one retryId per policy chain"))
                (unless (equal (%field prior :retry-id) id)
                  (%rel-refuse "llm/retry must keep one retryId per policy chain"))))
          (setf (relationship-state-retries state)
                (append (relationship-state-retries state) (list data)))))))

;;; ---------------------------------------------------------------------------
;;; Compaction
;;; ---------------------------------------------------------------------------

(defun %compaction-owner (state data subject)
  (let ((compaction (relationship-state-compaction state)))
    (unless (and compaction
                 (equal (relationship-compaction-id compaction)
                        (%field data :compaction-id))
                 (equal (relationship-compaction-command compaction)
                        (%field data :source-command-id)))
      (%rel-refuse (format nil "~a has no matching compaction/start" subject)))
    compaction))

(defun %span (state event data)
  (let* ((range (%rel-record (%field data :shadowed-range) "compaction shadowedRange"))
         (start (%surface-position
                 state (%rel-earlier (%field range :start) (%field event :seq)
                                     "compaction range start")))
         (end (%surface-position
               state (%rel-earlier (%field range :end) (%field event :seq)
                                   "compaction range end")))
         (seqs (%rel-array (%field data :shadowed-seqs) "compaction shadowedSeqs")))
    (unless (and start end (<= start end)
                 (let ((slice (subseq (relationship-state-surface state) start (1+ end))))
                   (and (= (length slice) (length seqs))
                        (loop for left across slice
                              for right across seqs
                              always (eql left right)))))
      (%rel-refuse (format nil "~a shadowedSeqs do not name an exact current surface span"
                           (%type-text (%field event :type)))))
    (let ((head (relationship-state-protected-head state)))
      (when (and head (find head seqs :test #'eql))
        (%rel-refuse "compaction cannot shadow the protected system head")))))

(defun %fold-compaction (state event data)
  (let ((type (%field event :type)))
    (when (member type '(:compaction/prune :compaction/summary) :test #'eq)
      (%span state event data))
    (when (eq type :compaction/prune) (return-from %fold-compaction nil))
    (if (eq type :compaction/start)
        (progn
          (when (relationship-state-compaction state)
            (%rel-refuse "compaction/start overlaps an open compaction"))
          (let ((owner (if (null (%field data :turn))
                           nil
                           (session-format-count (%field data :turn) "compaction turn"))))
            (unless (eql owner (relationship-state-turn state))
              (%rel-refuse "compaction/start does not match the open turn"))
            (setf (relationship-state-compaction state)
                  (make-relationship-compaction
                   (%rel-text (%field data :compaction-id) "compactionId")
                   (%field data :source-command-id)
                   owner (%field event :seq)))))
        (let ((current (%compaction-owner state data (%type-text type))))
          (unless (eql (relationship-compaction-turn current)
                       (relationship-state-turn state))
            (%rel-refuse (format nil "~a does not match the open turn" (%type-text type))))
          (if (eq type :compaction/summary)
              (progn
                (when (relationship-compaction-summarized current)
                  (%rel-refuse "compaction/summary repeats"))
                (setf (relationship-compaction-summarized current) t))
              (progn
                (unless (eql (%field data :turn) (relationship-compaction-turn current))
                  (%rel-refuse "compaction/end changes its owner turn"))
                (when (and (not (%member-present-p data :error))
                           (not (relationship-compaction-summarized current)))
                  (%rel-refuse "successful compaction/end requires one summary"))
                (setf (relationship-state-compaction state) nil)))))))

;;; ---------------------------------------------------------------------------
;;; Titles and commands
;;; ---------------------------------------------------------------------------

(defun %human-user-message-p (event known)
  "Whether EVENT is a known user/message whose source is the human user."
  (let ((data (%field event :data)))
    (and (eq (%field event :type) :user/message)
         (gethash (%field event :type) known)
         (is-session-format-json-object data)
         (let ((source (%field data :source)))
           (and (is-session-format-json-object source)
                (eq (%field source :kind) :user))))))

(defun %title-sources (state event data)
  "Validate TYPE's cited human messages, and a request's rendered prompt when it
carries one."
  (let* ((type (%field event :type))
         (references (%rel-array (%field data :message-seqs) "title messageSeqs"))
         (events (relationship-state-events state))
         (known (relationship-state-known state)))
    (when (eq type :session/title)
      (let ((source (%rel-record (%field data :source) "title source")))
        (unless (eql (zerop (length references))
                     (eq (%field source :kind) :user))
          (%rel-refuse
           "session/title messageSeqs must be empty exactly for a user title"))))
    (let ((seen (make-hash-table :test #'eql)))
      (loop for index below (length references)
            for seq = (%rel-earlier (aref references index)
                                    (%field event :seq)
                                    "title messageSeqs")
            for source = (and (< seq (length events)) (aref events seq))
            do (when (or (gethash seq seen)
                         (not (and source (%human-user-message-p source known))))
                 (%rel-refuse
                  (format nil "~a messageSeqs must cite distinct earlier human user/message events"
                          (%type-text type))))
               (setf (gethash seq seen) t)))
    (when (eq type :session/title-llm-request)
      (let* ((messages (%rel-array (%field data :messages) "title messages"))
             (first (and (plusp (length messages)) (aref messages 0)))
             (message (and first (%rel-record first "title message")))
             (content (and message (%rel-array (%field message :content)
                                               "title content")))
             (block (and content (plusp (length content)) (aref content 0)))
             (source (and message (%field message :source))))
        (unless (and (plusp (length references))
                     (= 1 (length messages))
                     message
                     (eq (%field message :role) :user)
                     (is-session-format-json-object source)
                     (let ((kind (%field source :kind)))
                       (or (eq kind :dsh-session-title-llm)
                           (equal kind "dsh-session-title-llm")))
                     (= 1 (length content))
                     (is-session-format-json-object block)
                     (eq (%type-tag (%field block :type) "title block type") :text))
          (%rel-refuse
           "session/title-llm-request messages do not represent messageSeqs"))))))

(defun %fold-command-done (state event data)
  (let ((id (%rel-text (%field data :command-id) "commandId")))
    (unless (gethash id (relationship-state-commands state))
      (%rel-refuse "command/done has no prior command/run"))
    (when (%member-present-p data :source-event-seq)
      (let* ((position (%rel-earlier (%field data :source-event-seq)
                                     (%field event :seq) "command sourceEventSeq"))
             (source (aref (relationship-state-events state) position)))
        (when (or (not (eq (%field data :kind) :success))
                  (member (%field source :type) '(:command/run :command/done) :test #'eq))
          (%rel-refuse "command/done has invalid sourceEventSeq"))))))

;;; ---------------------------------------------------------------------------
;;; The walk
;;; ---------------------------------------------------------------------------

(defun %accept (state event)
  (let ((type (%field event :type))
        (known (relationship-state-known state)))
    (when (and (gethash type known)
               (member type +relationship-types+ :test #'eq))
      (let ((data (%rel-record (%field event :data) (%type-text type))))
        (when (member type +step-event-types+ :test #'eq)
          (%require-step state event data))
        (when (and (member type '(:turn/start :turn/end) :test #'eq)
                   (relationship-state-compaction state)
                   (not (gethash (relationship-compaction-seq
                                  (relationship-state-compaction state))
                                 (relationship-state-orphan-compactions state))))
          (%rel-refuse (format nil "~a crosses an open compaction" (%type-text type))))
        (%fold-surface state event)
        (case type
          (:turn/start
           (unless (and (null (relationship-state-turn state))
                        (eql (%field data :turn) (relationship-state-next-turn state)))
             (%rel-refuse "turn/start does not open the expected turn"))
           (setf (relationship-state-turn state) (relationship-state-next-turn state))
           (setf (relationship-state-next-step state) 1)
           (clrhash (relationship-state-tools state)))
          (:turn/end
           (unless (and (relationship-state-turn state)
                        (eql (%field data :turn) (relationship-state-turn state))
                        (null (relationship-state-step state)))
             (%rel-refuse "turn/end does not match the open turn with no open step"))
           (%close-tools state type)
           (setf (relationship-state-turn state) nil)
           (incf (relationship-state-next-turn state)))
          (:step/start
           (unless (and (relationship-state-turn state)
                        (eql (%field data :turn) (relationship-state-turn state))
                        (null (relationship-state-step state))
                        (eql (%field data :step) (relationship-state-next-step state)))
             (%rel-refuse "step/start does not match the open turn and next step"))
           (setf (relationship-state-step state) (relationship-state-next-step state)))
          (:step/end
           (%require-step state event data)
           (%close-tools state type)
           (setf (relationship-state-step state) nil)
           (incf (relationship-state-next-step state)))
          ((:assistant/message :tool/call :tool/result)
           (%fold-tool state event data))
          (:developer/message
           (%require-turn state type)
           (when (%member-present-p data :header-seq)
             (let* ((header-seq (%rel-earlier (%field data :header-seq)
                                              (%field event :seq)
                                              "developer/message headerSeq"))
                    (header-event (aref (relationship-state-events state) header-seq))
                    (tools (and (eq (%field header-event :type) :request/header)
                                (let ((header-data (%field header-event :data)))
                                  (and (is-session-format-json-object header-data)
                                       (let ((header (%field header-data :header)))
                                         (and (is-session-format-json-object header)
                                              (%field header :tools))))))))
               (unless (eq (%field header-event :type) :request/header)
                 (%rel-refuse "developer/message headerSeq must reference an earlier request/header"))
               (unless (gethash (%field header-event :type) (relationship-state-known state))
                 (%rel-refuse "developer/message headerSeq must reference a known request/header"))
               (let* ((content (%rel-array
                                (%field (%rel-record (%field data :message)
                                                     "developer message")
                                        :content)
                                "developer content")))
                 (loop for index below (length content)
                       for value = (aref content index)
                       do (let ((block (and (is-session-format-json-object value) value)))
                            (when (and block
                                       (eq (%type-tag (%field block :type)
                                                      "developer block type")
                                           :tool-addition))
                              (let* ((tool-name (%field block :tool-name))
                                     (definitions
                                       (loop for tool across (if (%array-p tools) tools #())
                                             when (and (is-session-format-json-object tool)
                                                       (equal (%field tool :name) tool-name))
                                               collect tool)))
                                (unless (= 1 (length definitions))
                                  (%rel-refuse
                                   (format nil
                                           "developer/message tool-addition \"~a\" must name exactly one tool in headerSeq ~a"
                                           tool-name header-seq)))
                                (let ((definition (first definitions)))
                                  (unless (and (stringp (%field definition :description))
                                               (is-session-format-json-object
                                                (%field definition :parameters)))
                                    (%rel-refuse
                                     (format nil
                                             "developer/message tool-addition \"~a\" requires a complete tool definition in headerSeq ~a"
                                             tool-name header-seq))))))))))))
          (:request/header
           (%require-turn state type)
           (let* ((header (%rel-record (%field data :header) "request header"))
                  (config (%rel-record (%field header :config) "request config")))
             (setf (relationship-state-provider state) (%field config :provider))))
          (:request/context (%require-turn state type))
          ((:tool/ptc-dispatch-start :tool/ptc-dispatch)
           (%fold-dispatch state event data))
          ((:llm/retry :llm/retry-started)
           (%fold-retry state event data))
          ((:session/title :session/title-llm-request)
           (%title-sources state event data))
          (:command/run
           (let ((id (%rel-text (%field data :command-id) "commandId")))
             (when (gethash id (relationship-state-commands state))
               (%rel-refuse (format nil "command/run repeats commandId ~a" id)))
             (setf (gethash id (relationship-state-commands state)) t)))
          (:command/done (%fold-command-done state event data))
          ((:compaction/start :compaction/summary :compaction/end :compaction/prune)
           (%fold-compaction state event data))
          (:user/message
           (when (not (eq (%field event :surface-op) :append))
             (let ((source (%rel-record (%field data :source) "user message source")))
               (when (eq (%field source :kind) :compact-checkpoint)
                 (%compaction-owner state source "compaction checkpoint")))))
          (:session/end-seed
           (setf (relationship-state-compaction state) nil)))))))

(defun assert-v4-lifecycle-relationships (artifact known-event-types)
  "Validate ARTIFACT's native V4 lifecycle and ownership facts.

KNOWN-EVENT-TYPES is the installed reader's set: an event outside it is skipped, so
an unknown ignorable record is not interpreted.  Every known relationship event is
walked in order, and the first contradiction refuses."
  (let* ((state (%make-relationship-state artifact known-event-types))
         (events (%field artifact :events))
         (orphan (relationship-state-orphan-compactions state))
         (start nil))
    ;; The constructor's own first pass: an inherited end-seed closes a compaction
    ;; it did not open, and that span is exempt from the crossing rule.
    (loop for index below (length events)
          for event = (aref events index)
          when (gethash (%field event :type) known-event-types)
            do (case (%field event :type)
                 (:compaction/start (setf start (%field event :seq)))
                 (:compaction/end (setf start nil))
                 (:session/end-seed
                  (when start (setf (gethash start orphan) t))
                  (setf start nil))))
    (loop for index below (length events)
          for event = (aref events index)
          do (%accept state event))
    nil))
