;;;; suite.lisp --- the suite, its helpers, and its entry point
;;;;
;;;; Port of the three released v1-to-v2 spec files (codec, validation,
;;;; migration) to FiveAM, together with the testing helper the original keeps
;;;; in `src/testing/validation.ts'.  Each case builds physical rows and logical
;;;; artifacts as plists — the same shape the released JSON decoder hands the
;;;; codec — and checks either the decoded artifact or the error a codec,
;;;; validator, or migration reports.
;;;;
;;;; One case the original writes cannot be expressed here.
;;;;
;;;;   The two Proxy rows in codec.spec's recoverable-tail case
;;;;     A JavaScript `Proxy' whose `ownKeys' traps raise a non-Error, and one
;;;;     that raises a primitive, exist to exercise the branch that rewraps a
;;;;     failure that is not a `SessionFormatError'.  Common Lisp has no proxy, so
;;;;     only the `null' row of that case is ported; the error-rewrapping branch
;;;;     remains in `codec.lisp' unexercised, which is stated there.
;;;;
;;;; The migration spec's catalog harness is replaced by a direct stage harness
;;;; of the same shape: a chain demands every adjacent edge, and this suite is
;;;; about the v1-to-v2 edge alone (the full v0->v3 chain is exercised by
;;;; `eikonal.harness.session.session-format-catalog/tests'), so `MIGRATE-V1-TO-V2' builds that
;;;; stage directly and validates the target with the same testing helper the
;;;; catalog used as `restoreCurrent'.  The sibling v0-to-v1 migration IS ported.

(in-package #:eikonal.harness.session.session-format-v1-to-v2/tests)

(def-suite v1-to-v2-suite
  :description "Released v1-to-v2 physical codec, logical validators, and migration.")

(in-suite v1-to-v2-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, object entry order disregarded."
  (deep-equal-json a b))

(defun signalled-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun event-types (artifact)
  "The event types of ARTIFACT, as a vector."
  (map 'vector (lambda (event) (getf event :type)) (getf artifact :events)))

;;; ---------------------------------------------------------------------------
;;; Physical codec helpers
;;; ---------------------------------------------------------------------------

(defparameter minimal-physical-header
  '(:type :session :version 2 :id "codec" :created-at 1 :is-seeded nil :delegation-depth 0)
  "The minimal physical header the codec cases decode.")

(defparameter full-physical-header
  '(:type :session :version 2 :id "codec" :created-at 1 :cwd "/work"
    :parent-session "parent" :is-seeded nil :origin :subagent
    :delegation-depth 0 :agent-preset "default")
  "The complete physical header the codec cases decode.")

(defparameter minimal-logical-header
  '(:version 2 :id "codec" :created-at 1 :is-seeded nil :delegation-depth 0)
  "The minimal logical header the codec cases expect.")

(defun feedback (seq)
  "One `feedback/record' event."
  (list :type :feedback/record :seq seq :time (1+ seq)
        :data (list :text (format nil "feedback-~d" seq))))

(defun user-message (seq &optional source-event-seqs)
  "One surface `user/message' event, optionally citing SOURCE-EVENT-SEQS."
  (let ((event (list :type :user/message :seq seq :time (1+ seq)
                     :surface-op :append
                     :data (list :id (format nil "user-~d" seq) :role :user
                                 :content (vector (list :type :text :text "text"))
                                 :source (list :kind :user)))))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) source-event-seqs))
    event))

(defun codec-artifact (events &optional (header minimal-logical-header)
                                (inherited-event-count 0))
  "One codec-case artifact over EVENTS."
  (list :header header
        :inherited-event-count inherited-event-count
        :events events))

(defun decode-v2 (header rows &optional (recovery :strict))
  "Decode HEADER and ROWS through the released-v2 codec and answer the artifact."
  (let* ((decoder (funcall (session-format-codec-create-decoder
                            released-v2-session-format-codec)
                           header recovery))
         (collector (make-session-format-event-collector)))
    (map nil (lambda (row)
               (funcall (session-format-artifact-decoder-decode-row decoder) row collector))
         rows)
    (let ((inherited (funcall (session-format-artifact-decoder-finish decoder) collector)))
      (list :header (session-format-artifact-decoder-header decoder)
            :inherited-event-count inherited
            :events (session-format-event-collector-values collector)))))

(defun encode-v2 (source)
  "Encode SOURCE through the released-v2 encoder and answer header and rows."
  (list :header (funcall (session-format-current-encoder-encode-header
                          released-v2-session-format-encoder)
                         (getf source :header)
                         (getf source :inherited-event-count))
        :rows (map 'vector (lambda (event)
                             (funcall (session-format-current-encoder-encode-event
                                       released-v2-session-format-encoder)
                                      event))
                   (getf source :events))))

;;; ---------------------------------------------------------------------------
;;; Validation helpers
;;; ---------------------------------------------------------------------------

(defparameter +text-block+ '(:type :text :text "hello"))
(defparameter +usage+ '(:input-tokens 3 :output-tokens 2))
(defparameter +replay-state+ '(:response (:id "response") :blocks #("text-meta")))
(defparameter +default-assistant-stream+
  (vector '(:type :text-chunks :time0 3 :index 0 :dt #() :texts #("hello"))
          '(:type :chunk :time 4 :chunk (:type :usage :usage (:input-tokens 3 :output-tokens 2)))
          '(:type :chunk :time 5 :chunk (:type :finish :reason (:kind :stop)
                                              :replay-state (:response (:id "response")
                                                                       :blocks #("text-meta"))))))

(defun validation-event (type seq data &optional optional)
  "One validation-case event with time SEQ plus one."
  (let ((event (list :type type :seq seq :time (1+ seq) :data data)))
    (loop for (key value) on optional by #'cddr do (setf (getf event key) value))
    event))

(defun validation-artifact (events &optional (header '(:version 2 :id "validation" :created-at 1
                                                                 :is-seeded nil :delegation-depth 0))
                                         (inherited-event-count 0))
  "One validation-case artifact over EVENTS."
  (list :header header
        :inherited-event-count inherited-event-count
        :events events))

(defun user-data (&optional (id "user"))
  "One recorded human message payload."
  (list :id id :role :user :content (vector +text-block+) :source (list :kind :user)))

(defun assistant-data (&key (content (vector +text-block+))
                            (stream +default-assistant-stream+)
                            ((:usage usage) +usage+ usage-p)
                            ((:replay-state replay) +replay-state+ replay-p)
                            ((:interrupted interrupted) nil interrupted-p))
  "One recorded assistant message payload.

An explicit `:usage nil' or `:replay-state nil' omits that member, which is how
the original spells a legacy-empty projection."
  (let ((source (list :kind :model :provider "mock" :model "mock")))
    (unless (and replay-p (null replay))
      (setf (getf source :replay-state) (if replay-p replay +replay-state+)))
    (let ((data (list :turn 1 :step 1
                      :message (list :id "assistant" :role :assistant
                                     :content content :source source)
                      :stream stream)))
      (unless (and usage-p (null usage))
        (setf (getf data :usage) (if usage-p usage +usage+)))
      (when interrupted-p
        (setf (getf data :interrupted) interrupted))
      data)))

(defun tool-result-data (include-meta)
  "One recorded tool result payload, with a durable meta member when asked."
  (let ((data (list :turn 1 :step 1
                    :message (list :id "tool" :role :user
                                   :content (vector (list :type :tool-result
                                                          :tool-call-id "call"
                                                          :content (vector +text-block+)
                                                          :is-error nil))
                                   :source (list :kind :tool :call-id "call")))))
    (when include-meta
      (setf (getf data :meta) (list :durable t)))
    data))

(defun assistant-lifecycle (type data)
  "One five-event assistant lifecycle whose middle event is TYPE carrying DATA."
  (let ((middle (validation-event type 2 data)))
    (when (eq type :assistant/message)
      (setf (getf middle :surface-op) :append))
    (validation-artifact
     (vector (validation-event :turn/start 0 (list :turn 1))
             (validation-event :step/start 1 (list :turn 1 :step 1))
             middle
             (validation-event :step/end 3 (list :turn 1 :step 1))
             (validation-event :turn/end 4 (list :turn 1 :reason (list :kind :completed)))))))

;;; ---------------------------------------------------------------------------
;;; The testing helper the original keeps in src/testing/validation.ts
;;; ---------------------------------------------------------------------------

(defun %v2-event-type-predicate ()
  "A predicate admitting every frozen released-v2 event type."
  (lambda (type) (and (find type +released-v2-event-types+ :test #'eq) t)))

(defun %v2-payload (event disposition)
  "Validate one released-v2 payload against its frozen DISPOSITION.

This is the shape the original's `assertPayload' takes: the disposition's
required and optional keys and its opaque members are checked here, and every
nested semantic is the sibling package's own `assert-released-payload-semantics',
which the ported build shares.  An attempted or committed Assistant stream is
expanded, each member is validated as an `assistant/chunk', and a committed
message is then cross-checked against the assembled blocks, usage, and replay
state."
  (let* ((type (getf event :type))
         (seq (getf event :seq))
         (label (format nil "~a ~a" (%event-label-text type) seq))
         (data (eikonal.harness.session.session-format-v1-to-v2::released-v2-record
                (getf event :data) (format nil "~a data" label))))
    (eikonal.harness.session.session-format-v1-to-v2::assert-released-v2-keys
     data (getf disposition :required) (getf disposition :optional)
     (format nil "~a data" label))
    (dolist (key (getf disposition :opaque))
      (when (eikonal.harness.session.session-format-v1-to-v2::%member-present-p data key)
        (snapshot-session-format-json (getf data key)
                                      (format nil "~a opaque ~a" label
                                              (eikonal.harness.session.session-format-v1-to-v2::%member-name key)))))
    (when (member type '(:assistant/attempt :assistant/message) :test #'eq)
      (let ((turn (session-format-count (getf data :turn) (format nil "~a turn" label)))
            (step (session-format-count (getf data :step) (format nil "~a step" label)))
            (assembler (make-block-assembler))
            (timed nil))
        (handler-case
            (progn
              (setf timed (expand-assistant-stream (getf data :stream)))
              (loop for member across timed
                    do (assert-released-payload-semantics
                        (list :type :assistant/chunk :seq seq :time (getf member :time)
                              :data (list :turn turn :step step :chunk (getf member :chunk)))
                        2)
                       (assembler-push assembler (getf member :chunk))))
          (error (condition)
            (error 'session-format-error
                   :message (format nil "~a has an invalid embedded stream" label)
                   :cause condition)))
        (when (eq type :assistant/attempt)
          (return-from %v2-payload nil))
        (assert-released-payload-semantics event 2)
        (when (plusp (length timed))
          (let* ((message (eikonal.harness.session.session-format-v1-to-v2::released-v2-record
                           (getf data :message) (format nil "assistant/message ~a message" seq)))
                 (content (if (eq (getf data :interrupted) t)
                              (assembler-interrupted-blocks assembler)
                              (assembler-blocks assembler))))
            (unless (deep-equal-json (getf message :content) content)
              (error 'session-format-error
                     :message (format nil "assistant/message ~a message content disagrees with its embedded stream"
                                      seq)))
            (unless (deep-equal-json (getf data :usage) (assembler-usage assembler))
              (error 'session-format-error
                     :message (format nil "assistant/message ~a usage disagrees with its embedded stream" seq)))
            (let ((source (eikonal.harness.session.session-format-v1-to-v2::released-v2-record
                           (getf message :source) (format nil "assistant/message ~a source" seq))))
              (unless (deep-equal-json (getf source :replay-state) (assembler-replay-state assembler))
                (error 'session-format-error
                       :message (format nil "assistant/message ~a replay state disagrees with its embedded stream"
                                        seq)))))))
      (return-from %v2-payload nil))
    (when (eq type :session/end-seed)
      (when (and (eikonal.harness.session.session-format-v1-to-v2::%member-present-p data :inherited)
                 (not (eq (getf data :inherited) t)))
        (error 'session-format-error
               :message (format nil "session/end-seed ~a inherited must be true when present" seq)))
      (return-from %v2-payload nil))
    (assert-released-payload-semantics event 2))
  nil)

(defun assert-released-v2-artifact (artifact)
  "Validate the frozen released-v2 writer image in tests."
  (eikonal.harness.session.session-format-v1-to-v2::assert-released-v2-physical-artifact artifact)
  (loop for index from 0 below (length (getf artifact :events))
        for event = (aref (getf artifact :events) index)
        for type = (getf event :type)
        for disposition = (eikonal.harness.session.session-format-v1-to-v2::released-v2-event-disposition type)
        do (unless disposition
             (error 'session-format-unsupported-migration-error
                    :message (format nil "format v2 contains unknown event type ~a at seq ~d"
                                     (eikonal.harness.session.session-format-v1-to-v2::%key-text type) index)))
           (when (member type '(:user/message :assistant/message :tool/result) :test #'eq)
             (assert-released-surface-metadata event index type :forbid-assistant))
           (%v2-payload event disposition))
  (restore-released-v2-artifact artifact (%v2-event-type-predicate))
  nil)

;;; ---------------------------------------------------------------------------
;;; Migration helpers
;;; ---------------------------------------------------------------------------

(defun %event-label-text (type)
  "TYPE as the log spells it, downcased."
  (string-downcase (symbol-name type)))

(defun v1-header (&key (id "stage") (created-at 1) (seeded nil) (parent nil))
  "One released-v1 logical header."
  (append (list :version 1 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)))

(defun v1-event (type seq time data)
  "One released-v1 event."
  (list :type type :seq seq :time time :data data))

(defun v1-artifact (header inherited-event-count events)
  "One released-v1 artifact."
  (list :header header
        :inherited-event-count inherited-event-count
        :events events))

(defun %v1-stage (header cut kind)
  "Build one v1-to-v2 stage over HEADER."
  (funcall (session-format-migration-create-stage session-format-v1-to-v2)
           (list :source-header header
                 :target-header (funcall (session-format-migration-migrate-header
                                          session-format-v1-to-v2) header)
                 :source-inherited-event-count cut
                 :source-kind kind)))

(defun stage-harness (&key (id "stage") (source-cut 0) (seeded nil) (source-kind :decoded))
  "One migration stage and the collector it emits into."
  (let ((header (v1-header :id id :seeded seeded :parent (when seeded "parent"))))
    (list :stage (%v1-stage header source-cut source-kind)
          :output (make-session-format-event-collector))))

(defun migrate-v1-to-v2 (source)
  "Run the v1-to-v2 stage over a decoded SOURCE and validate its target.

The original builds a catalog over the v0-to-v1 and v1-to-v2 edges and asks it to
restore a v1 header; a v1 source needs only the second edge, and the sibling
v0-to-v1 migration is not ported, so the stage is built here directly and the
target is validated with the same helper the catalog used."
  (let* ((header (getf source :header))
         (stage (%v1-stage header (getf source :inherited-event-count) :decoded))
         (collector (make-session-format-event-collector)))
    (loop for event across (getf source :events)
          do (funcall (session-format-migration-stage-transform-event stage) event collector))
    (let* ((inherited (funcall (session-format-migration-stage-finish stage) collector))
           (target (list :header (funcall (session-format-migration-migrate-header
                                           session-format-v1-to-v2) header)
                         :inherited-event-count inherited
                         :events (session-format-event-collector-values collector))))
      (assert-released-v2-artifact target)
      target)))

(defun packed-run (&key (first-seq 0) (event-count 1) (turn 1) (step 1)
                        (last-time 0) stream)
  "One released packed Assistant run, built by the sibling's own constructor."
  (eikonal.harness.session.session-format-v0-to-v1::make-released-assistant-chunk-run
   :first-seq first-seq
   :event-count event-count
   :turn turn
   :step step
   :last-seq (+ first-seq event-count -1)
   :last-time last-time
   :stream stream))

(defun generic-run (first-seq event-count expand)
  "One codec-owned compact run with no special handling."
  (make-session-format-event-run :run-type :test-run
                                 :first-seq first-seq
                                 :event-count event-count
                                 :expand expand))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'v1-to-v2-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: released v1-to-v2 Session format port~%" passed)
    (unless passed
      (error "The released v1-to-v2 Session format test suite failed."))
    passed))