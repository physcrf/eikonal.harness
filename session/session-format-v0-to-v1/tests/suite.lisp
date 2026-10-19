;;;; suite.lisp --- the suite, its helpers, and its entry point
;;;;
;;;; Port of the five released v0/v1 spec files (codec, validation,
;;;; relationships, legacy, migration) to FiveAM.  Each case builds a physical
;;;; header and rows as plists — the same shape the released JSON decoder hands
;;;; the codec — and checks either the decoded artifact or the error the codec or
;;;; validator reports.
;;;;
;;;; The migration spec restores through a catalog, exactly as the original's
;;;; `src/testing/restore.ts' facade does; that facade's two artifact validators
;;;; are rebuilt here from this package's own `assertReleasedEventPayload' and
;;;; `assertReleasedArtifactRelationships' plus the two private names its
;;;; coordinate walk needs (`assertReleasedSessionFormatHeader' and
;;;; `assertReleasedArtifactCoordinates', reached through `::').  One fragment
;;;; differs from the original: a member name in a refusal is spelled the way
;;;; this port's log spells it, so the v0-only-member refusal names
;;;; `session-format-version' rather than upstream's `sessionFormatVersion'.

(in-package #:eikonal.harness.session.session-format-v0-to-v1/tests)

(def-suite v0-to-v1-suite
  :description "Released v0 and v1 physical codecs, logical validators, and cross-event relationships.")

(in-suite v0-to-v1-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure, vector- and case-sensitively."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun signalled-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun remove-key (plist key)
  "PLIST with the KEY pair removed, for building malformed headers."
  (loop for (k v) on plist by #'cddr
        unless (eq k key) append (list k v)))

;;; ---------------------------------------------------------------------------
;;; A test sink that retains runs without expanding them
;;; ---------------------------------------------------------------------------

(defstruct %test-sink
  "A sink that retains events and runs exactly as emitted."
  (values (make-array 8 :adjustable t :fill-pointer 0)))

(defmethod emit-event ((sink %test-sink) event)
  (vector-push-extend event (%test-sink-values sink))
  nil)

(defmethod emit-run ((sink %test-sink) run)
  (vector-push-extend run (%test-sink-values sink))
  nil)

;;; ---------------------------------------------------------------------------
;;; Codec helpers
;;; ---------------------------------------------------------------------------

(defparameter +full-header+
  '(:type :session :version 1 :id "codec" :created-at 1 :cwd "/work"
    :parent-session "parent" :seed-length 0 :origin :subagent
    :delegation-depth 1 :agent-preset "default")
  "The full physical header the codec cases decode.")

(defun decode-artifact (codec header rows &optional (recovery :strict))
  "Decode HEADER and ROWS through CODEC and answer the artifact plist.

The event collector expands runs, so a packed row is recovered as the
assistant/chunk events it stands for."
  (let* ((decoder (funcall (session-format-codec-create-decoder codec)
                           header recovery))
         (collector (make-session-format-event-collector)))
    (dolist (row rows)
      (funcall (session-format-artifact-decoder-decode-row decoder) row collector))
    (let ((inherited (funcall (session-format-artifact-decoder-finish decoder)
                              collector)))
      (list :header (session-format-artifact-decoder-header decoder)
            :inherited-event-count inherited
            :events (session-format-event-collector-values collector)))))

(defun decode-rows-retaining-runs (codec header rows &optional (recovery :strict))
  "Decode through CODEC with a sink that keeps packed runs as runs."
  (let* ((decoder (funcall (session-format-codec-create-decoder codec)
                           header recovery))
         (sink (make-%test-sink)))
    (dolist (row rows)
      (funcall (session-format-artifact-decoder-decode-row decoder) row sink))
    (funcall (session-format-artifact-decoder-finish decoder) sink)
    (%test-sink-values sink)))

;;; ---------------------------------------------------------------------------
;;; Codec tests
;;; ---------------------------------------------------------------------------

(test decodes-every-physical-header-field-and-seeded-zero-cut
  (let ((decoded (decode-artifact released-v1-session-format-codec +full-header+ nil)))
    (is (same (getf decoded :header)
              '(:version 1 :id "codec" :created-at 1 :cwd "/work"
                :parent-session "parent" :is-seeded t :origin :subagent
                :delegation-depth 1 :agent-preset "default")))
    (is (eql (getf decoded :inherited-event-count) 0))
    (is (same (getf decoded :events) #()))))

(test decodes-an-unseeded-physical-header
  ;; A physical header that carries no SEED-LENGTH is the unseeded case, which the
  ;; codec's own derived header spells as a Common Lisp boolean: NIL.
  (let ((decoded (decode-artifact released-v1-session-format-codec
                                  (remove-key +full-header+ :seed-length) nil)))
    (is (same (getf decoded :header)
              '(:version 1 :id "codec" :created-at 1 :cwd "/work"
                :parent-session "parent" :is-seeded nil :origin :subagent
                :delegation-depth 1 :agent-preset "default")))
    (is (eql (getf decoded :inherited-event-count) 0))
    (is (same (getf decoded :events) #()))))

(test decode-header-rejects-malformed-physical-headers
  (flet ((reject (header)
           (is (signalled-p (lambda ()
                              (decode-artifact released-v1-session-format-codec
                                               header nil))))))
    (reject nil)
    (reject (list* :type :other (remove-key +full-header+ :type)))
    (reject (list* :version 0 (remove-key +full-header+ :version)))
    (reject (list* :id 1 (remove-key +full-header+ :id)))
    (reject (list* :created-at -1 (remove-key +full-header+ :created-at)))
    (reject (list* :delegation-depth -1 (remove-key +full-header+ :delegation-depth)))))

(test decodes-one-ordinary-event-row
  (let ((decoded (decode-artifact
                  released-v1-session-format-codec +full-header+
                  (list '(:type :turn/start :seq 0 :time 1
                          :data (:turn 1))))))
    (is (same (getf decoded :events)
              #((:type :turn/start :seq 0 :time 1 :data (:turn 1)))))))

(test packed-text-chunk-run-expands-to-assistant-chunks
  (let* ((row '(:type :text-chunks :seq0 0 :time0 10
                :data (:turn 1 :step 1 :index 0 :dt #(5)
                        :texts #("hello" "world"))))
         (values (decode-rows-retaining-runs released-v1-session-format-codec
                                             +full-header+ (list row))))
    (is (= (length values) 1))
    (let ((run (aref values 0)))
      (is (session-format-event-run-p run))
      (is (is-released-assistant-chunk-run run))
      (is (eql (session-format-event-run-first-seq run) 0))
      (is (eql (session-format-event-run-event-count run) 2))
      (let ((expanded (funcall (session-format-event-run-expand run))))
        (is (same expanded
                   '((:type :assistant/chunk :seq 0 :time 10
                      :data (:turn 1 :step 1
                             :chunk (:type :text-delta :index 0 :text "hello")))
                     (:type :assistant/chunk :seq 1 :time 15
                      :data (:turn 1 :step 1
                             :chunk (:type :text-delta :index 0 :text "world"))))))))))

(test packed-tool-call-run-carries-the-name-optionally
  (let* ((row '(:type :tool-call-chunks :seq0 0 :time0 10
                :data (:turn 1 :step 1 :index 0 :id "c" :dt #()
                        :args #("{\"a\":1}") :name "echo")))
         (values (decode-rows-retaining-runs released-v1-session-format-codec
                                             +full-header+ (list row)))
         (run (aref values 0))
         (expanded (funcall (session-format-event-run-expand run))))
    (is (string= (getf (getf (getf (first expanded) :data) :chunk) :name) "echo"))))

(test seq-ranges-flatten-into-exact-numbers
  (let* ((prior (loop for seq from 0 below 5
                      collect (list :type :session/end-seed :seq seq :time 1 :data nil)))
         (row '(:type :tool/result :seq 5 :time 1 :surface-op :append
                :source-event-seqs #(1 #(2 4))
                :data (:message #())))
         (decoded (decode-artifact released-v1-session-format-codec +full-header+
                                   (append prior (list row)))))
    (is (same (getf (aref (getf decoded :events) 5) :source-event-seqs)
              #(1 2 3 4)))))

(test seq-ranges-normalize-an-integral-float
  ;; A released log is JSON, where `5.0' and `5' are one number; this port's
  ;; reader keeps them apart, so a member that spells a position exactly is
  ;; normalized before it is admitted.
  (let* ((prior (loop for seq from 0 below 5
                      collect (list :type :session/end-seed :seq seq :time 1 :data nil)))
         (row '(:type :tool/result :seq 5 :time 1 :surface-op :append
                :source-event-seqs #(1.0 #(2.0 4.0))
                :data (:message #())))
         (decoded (decode-artifact released-v1-session-format-codec +full-header+
                                   (append prior (list row)))))
    (is (same (getf (aref (getf decoded :events) 5) :source-event-seqs)
              #(1 2 3 4)))))

(test recoverable-scan-keeps-the-first-issue-and-drops-later-rows
  (let ((decoded (decode-artifact
                  released-v1-session-format-codec +full-header+
                  (list '(:type :turn/start :seq 0 :time 1 :data (:turn 1))
                        '(:type :turn/start :seq 4 :time 2 :data (:turn 2))
                        '(:type :step/start :seq 1 :time 3 :data (:turn 1 :step 0)))
                  :recoverable)))
    (is (= (length (getf decoded :events)) 1))))

;;; ---------------------------------------------------------------------------
;;; Validation helpers
;;; ---------------------------------------------------------------------------

(defun v0-event (type seq data)
  "One event plist with TYPE, SEQ, time 1, and DATA as its plist."
  (list :type type :seq seq :time 1 :data data))

(defun header-with (version &rest overrides)
  "A released logical header at VERSION, with OVERRIDES spliced in."
  (let ((base (list :version version :id "s" :created-at 1
                    :is-seeded t :delegation-depth 0)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf base key) value))
    base))

;;; ---------------------------------------------------------------------------
;;; Validation tests
;;; ---------------------------------------------------------------------------

(test assert-released-v1-header-accepts-a-well-formed-header
  (finishes (assert-released-v1-header (header-with 1))))

(test assert-released-v1-header-rejects-wrong-version
  (is (signalled-p (lambda () (assert-released-v1-header (header-with 0))))))

(test assert-released-event-payload-accepts-known-payloads
  (finishes (assert-released-event-payload
             (v0-event :turn/start 0 '(:turn 1)) 1))
  (finishes (assert-released-event-payload
             (v0-event :assistant/message 1
                       '(:turn 1 :step 1
                         :message (:id "m1" :role :assistant :content #()
                                   :source (:kind :model :provider "test" :model "test"))))
             1)))

(test assert-released-event-payload-rejects-subagent-descriptor-wrong-version
  (is (signalled-p (lambda ()
                     (assert-released-event-payload
                      (v0-event :subagent/descriptor 0 '(:version 2)) 0)))))

(test a-nullable-member-is-null-rather-than-absent
  ;; A compaction outside any turn records JSON null, which is the symbol NULL
  ;; here and is the one value the nullable check skips; a member that is false
  ;; reads as NIL, is not null, and reaches the count check, which refuses it.
  (finishes (assert-released-event-payload
             (v0-event :compaction/start 0 '(:compaction-id "c" :turn null)) 1))
  (is (signalled-with
       "turn must be a non-negative safe integer"
       (lambda ()
         (assert-released-event-payload
          (v0-event :compaction/start 0 '(:compaction-id "c" :turn nil)) 1)))))

(test a-boolean-member-is-t-or-nil
  ;; A JSON boolean is T or NIL here: false is NIL, and the member is required,
  ;; so %BOOLEAN-VALUE admits it.  JSON null is the symbol NULL and is not a
  ;; boolean, so it is refused.
  (finishes (assert-released-event-payload (v0-event :plan/mode 0 '(:active nil)) 1))
  (finishes (assert-released-event-payload (v0-event :plan/mode 0 '(:active t)) 1))
  (is (signalled-with
       "active must be a boolean"
       (lambda ()
         (assert-released-event-payload (v0-event :plan/mode 0 '(:active null)) 1)))))

(test a-legacy-goal-text-keeps-the-wire-member-spelling
  ;; The goal state is recorded inside the message text, which the released
  ;; harness wrote: its member names are the wire's camel case, so a payload
  ;; rebuilt from this port's downcased symbols would never match a real log.
  (let* ((ref '(:id "g" :revision 1))
         (change (list :kind :goal/change :version 1 :operation :clear
                       :cleared ref :cleared-at 7))
         (source (list :kind :goal :goal-id "g" :revision 1 :round 0 :change change))
         (message (lambda (text)
                    (list :id "m1" :role :user
                          :content (vector (list :type :text :text text))))))
    (finishes
     (eikonal.harness.session.session-format-v0-to-v1::%legacy-goal-message-value
      (funcall message
               (format nil "<goal_state>~a</goal_state>"
                       (eikonal.harness.util.json:json-stringify
                        (list "cleared" ref "clearedAt" 7))))
      source "user/message 2"))
    (is (signalled-with
         "legacy goal content does not match its change"
         (lambda ()
           (eikonal.harness.session.session-format-v0-to-v1::%legacy-goal-message-value
            (funcall message
                     (concatenate 'string
                                  "<goal_state>{\"cleared\":{\"id\":\"g\",\"revision\":1},"
                                  "\"cleared-at\":7}</goal_state>"))
            source "user/message 2"))))))

(test restore-released-v1-artifact-checks-coordinates
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (v0-event :turn/start 0 '(:turn 1))
                                        (v0-event :turn/end 1 '(:turn 1))))))
    (finishes (restore-released-v1-artifact artifact
                                             (lambda (type)
                                               (released-v0-event-disposition type))))))

;;; ---------------------------------------------------------------------------
;;; Relationships helpers
;;; ---------------------------------------------------------------------------

(defun rel-event (type seq data)
  "One event for a relationship walk."
  (list :type type :seq seq :time 1 :data data))

(defun surface-event (type seq data &key surface-op source-event-seqs)
  "One surface event with its operation marker."
  (let ((event (rel-event type seq data)))
    (when surface-op (setf (getf event :surface-op) surface-op))
    (when source-event-seqs (setf (getf event :source-event-seqs) source-event-seqs))
    event))

;;; ---------------------------------------------------------------------------
;;; Relationships tests
;;; ---------------------------------------------------------------------------

(test turn-start-opens-the-first-turn
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :turn/start 0 '(:turn 1))
                                        (rel-event :turn/end 1 '(:turn 1))))))
    (finishes (assert-released-artifact-relationships artifact))))

(test turn-start-must-open-the-expected-turn
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :turn/start 0 '(:turn 2))))))
    (is (signalled-with "does not open expected turn"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test step-requires-an-open-step
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :turn/start 0 '(:turn 1))
                                        (rel-event :assistant/chunk 1 '(:turn 1 :step 1
                                                                         :chunk (:type :text-delta :index 0 :text "x")))))))
    (is (signalled-with "does not match an open turn and step"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test tool-call-must-match-an-advertised-call
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :step/start 1 '(:turn 1 :step 1))
                                 (surface-event :assistant/message 2
                                                '(:turn 1 :step 1
                                                  :message (:id "am" :role :assistant
                                                            :content #((:type :tool-call
                                                                        :id "c1"
                                                                        :name "echo"
                                                                        :arguments "{}"))
                                                            :source (:kind :model :provider "mock" :model "mock")))
                                                :surface-op :append)
                                 (rel-event :tool/call 3
                                            '(:turn 1 :step 1
                                              :call-id "c1" :name "echo" :arguments "{}"))
                                 (surface-event :tool/result 4
                                                '(:turn 1 :step 1
                                                  :message (:id "tr" :role :user
                                                            :content #((:type "tool-result"
                                                                        :tool-call-id "c1"
                                                                        :content #()
                                                                        :is-error nil))
                                                            :source (:kind :tool :call-id "c1")))
                                                :surface-op :append)
                                 (rel-event :step/end 5 '(:turn 1 :step 1))
                                 (rel-event :turn/end 6 '(:turn 1))))))
    (finishes (assert-released-artifact-relationships artifact))))

(test tool-call-mismatch-is-refused
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :step/start 1 '(:turn 1 :step 1))
                                 (surface-event :assistant/message 2
                                                '(:turn 1 :step 1
                                                  :message (:id "am" :role :assistant
                                                            :content #((:type :tool-call
                                                                        :id "c1"
                                                                        :name "echo"
                                                                        :arguments "{}"))
                                                            :source (:kind :model :provider "mock" :model "mock")))
                                                :surface-op :append)
                                 (rel-event :tool/call 3
                                            '(:turn 1 :step 1
                                              :call-id "c1" :name "other" :arguments "{}"))))))
    (is (signalled-with "does not match one advertised tool call"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test turn-end-leaves-no-unresolved-tool
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :step/start 1 '(:turn 1 :step 1))
                                 (surface-event :assistant/message 2
                                                '(:turn 1 :step 1
                                                  :message (:id "am" :role :assistant
                                                            :content #((:type :tool-call
                                                                        :id "c1"
                                                                        :name "echo"
                                                                        :arguments "{}"))
                                                            :source (:kind :model :provider "mock" :model "mock")))
                                                :surface-op :append)
                                 (rel-event :step/end 3 '(:turn 1 :step 1))
                                 (rel-event :turn/end 4 '(:turn 1))))))
    (is (signalled-with "leaves unresolved tool call"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test an-unreleased-event-does-not-stop-the-relationship-walk
  ;; An event this generation's frozen inventory does not know is skipped, not
  ;; treated as the end of the walk: the events after it are still checked.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :turn/start 0 '(:turn 1))
                                        (rel-event :some/future-event 1 '(:anything 1))
                                        (rel-event :turn/end 2 '(:turn 99))))))
    (is (signalled-with "has no matching open turn"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test an-advertised-tool-call-after-a-text-block-is-still-registered
  ;; The content-block walk skips a block that is not a tool call rather than
  ;; stopping at the first one, so a call advertised after text is still matched
  ;; by its own tool/call.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :step/start 1 '(:turn 1 :step 1))
                                 (surface-event :assistant/message 2
                                                '(:turn 1 :step 1
                                                  :message (:id "am" :role :assistant
                                                            :content #((:type :text :text "thinking")
                                                                       (:type :tool-call
                                                                        :id "c1"
                                                                        :name "echo"
                                                                        :arguments "{}"))
                                                            :source (:kind :model :provider "mock"
                                                                           :model "mock")))
                                                :surface-op :append)
                                 (rel-event :tool/call 3
                                            '(:turn 1 :step 1
                                              :call-id "c1" :name "echo" :arguments "{}"))
                                 (surface-event :tool/result 4
                                                '(:turn 1 :step 1
                                                  :message (:id "tr" :role :user
                                                            :content #((:type :tool-result
                                                                        :tool-call-id "c1"
                                                                        :content #()
                                                                        :is-error nil))
                                                            :source (:kind :tool :call-id "c1")))
                                                :surface-op :append)
                                 (rel-event :step/end 5 '(:turn 1 :step 1))
                                 (rel-event :turn/end 6 '(:turn 1))))))
    (finishes (assert-released-artifact-relationships artifact))))

(test compaction-start-and-end-must-match
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :compaction/start 1 '(:compaction-id "c" :turn 1))
                                 (rel-event :compaction/end 2 '(:compaction-id "other" :turn 1
                                                                 :error "x"))))))
    (is (signalled-with "has no matching compaction/start"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test a-compaction-turn-reads-null-outside-a-turn
  ;; A compaction outside any turn records turn null, which the symbol NULL
  ;; spells, and then the walk must find no open turn; a null turn beside an
  ;; open one is refused the same way a mismatched number is.
  (let ((outside (list :header (header-with 1)
                       :inherited-event-count 0
                       :events (vector (rel-event :compaction/start 0
                                                  '(:compaction-id "c" :turn null))
                                       (rel-event :compaction/end 1
                                                  '(:compaction-id "c" :turn null
                                                    :error "x"))))))
    (finishes (assert-released-artifact-relationships outside)))
  (let ((inside (list :header (header-with 1)
                      :inherited-event-count 0
                      :events (vector (rel-event :turn/start 0 '(:turn 1))
                                      (rel-event :compaction/start 1
                                                 '(:compaction-id "c" :turn null))))))
    (is (signalled-with "does not match the open turn"
                        (lambda () (assert-released-artifact-relationships inside))))))

(test command-done-requires-a-prior-command-run
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :command/done 0
                                                   '(:command-id "cmd" :kind :success))))))
    (is (signalled-with "has no prior command/run"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test surface-append-extends-the-surface
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (surface-event :user/message 0
                                                '(:source (:kind :user))
                                                :surface-op :append)
                                 (rel-event :compaction/prune 1
                                            '(:shadowed-range (:start 0 :end 0)
                                              :shadowed-seqs #(0)))))))
    (finishes (assert-released-artifact-relationships artifact))))

;;; ---------------------------------------------------------------------------
;;; Migration helpers
;;; ---------------------------------------------------------------------------

(defun v0-event-type-p (type)
  "The released-v0 vocabulary as a predicate, admitting every v0 event type."
  (and (released-v0-event-disposition type) t))

(defun assert-v1-artifact (artifact)
  "Validate one released-v1 logical artifact, as the original's testing facade does."
  (eikonal.harness.session.session-format-v0-to-v1::assert-released-session-format-header
   (getf artifact :header) 1)
  (eikonal.harness.session.session-format-v0-to-v1::assert-released-artifact-coordinates
   artifact nil #'v0-event-type-p nil t)
  (loop for event across (getf artifact :events)
        do (when (released-v0-event-disposition (getf event :type))
             (assert-released-event-payload event 1)))
  (assert-released-artifact-relationships artifact)
  artifact)

(defun assert-v1-migration-source (artifact)
  "Validate one v1 migration source artifact, as the original's testing facade does."
  (eikonal.harness.session.session-format-v0-to-v1::assert-released-session-format-header
   (getf artifact :header) 1)
  (eikonal.harness.session.session-format-v0-to-v1::assert-released-artifact-coordinates
   artifact nil #'v0-event-type-p nil t)
  (loop for event across (getf artifact :events)
        do (when (released-v0-event-disposition (getf event :type))
             (assert-released-event-payload event 1)))
  (assert-released-artifact-relationships artifact (list :legacy-interrupted-turn-restart t))
  artifact)

(defparameter +migration-catalog+
  (create-session-format-catalog
   :current-version 1
   :codecs (list released-v0-session-format-codec released-v1-session-format-codec)
   :current-encoder (make-session-format-current-encoder
                     :encode-header (lambda (header inherited-event-count)
                                      (declare (ignore inherited-event-count))
                                      header)
                     :encode-event (lambda (event) event))
   :migrations (list session-format-v0-to-v1)
   :restore-current #'assert-v1-artifact
   :restore-transformed-current #'assert-v1-migration-source
   :restore-current-header #'assert-released-v1-header)
  "The restore-only catalog the original's testing facade builds over this edge.")

(defun restore-through (header rows recovery validation)
  "Restore ROWS through +MIGRATION-CATALOG+ and answer the finished artifact."
  (let ((restore (session-format-catalog-create-restore
                  +migration-catalog+ header
                  (list :recovery recovery :validation validation))))
    (dolist (row rows)
      (session-format-restore-decode-row restore row))
    (session-format-restore-finish restore)))

(defun restore-v0-to-v1 (header rows &optional (recovery :strict))
  "Restore released-v0 ROWS through the production decoder and v0-to-v1 stage."
  (restore-through header rows recovery :transformed))

(defun restore-v1 (header rows &optional (recovery :strict))
  "Restore released-v1 ROWS through the production decoder and current collector."
  (restore-through header rows recovery :current))

(defun migration-stage (id &key source-header (source-inherited-event-count 0)
                             (source-kind :decoded))
  "One v0-to-v1 stage over a v0 header with ID, as createMigrationStage builds one."
  (let ((source-header (or source-header
                           (list :version 0 :id id :created-at 1
                                 :is-seeded nil :delegation-depth 0))))
    (funcall (session-format-migration-create-stage session-format-v0-to-v1)
             (list :source-header source-header
                   :target-header (funcall (session-format-migration-migrate-header
                                            session-format-v0-to-v1)
                                           source-header)
                   :source-inherited-event-count source-inherited-event-count
                   :source-kind source-kind))))

(defun transform-one (stage event)
  "Transform EVENT through STAGE and answer the settled target events as a vector."
  (let ((collector (make-session-format-event-collector)))
    (funcall (session-format-migration-stage-transform-event stage) event collector)
    (session-format-event-collector-values collector)))

(defun %transformed-compaction-ids (events)
  "The compaction id each transformed EVENT carries, or NIL for one carrying none."
  (map 'list
       (lambda (event)
         (if (eq (getf event :type) :user/message)
             (getf (getf (getf event :data) :source) :compaction-id)
             (getf (getf event :data) :compaction-id)))
       events))

;;; ---------------------------------------------------------------------------
;;; Migration tests
;;; ---------------------------------------------------------------------------

(test the-identity-edge-changes-only-the-version-of-a-canonical-decoded-artifact
  (let* ((header (list :type :session :version 0 :id "identity" :created-at 1
                       :cwd "/work" :delegation-depth 0))
         (rows (list (list :type :turn/start :seq 0 :time 2 :data (list :turn 1))
                     (list :type :step/start :seq 1 :time 3 :data (list :turn 1 :step 1))
                     (list :type :text-chunks :seq0 2 :time0 4
                           :data (list :turn 1 :step 1 :index 0
                                       :dt (vector 1 1) :texts (vector "a" "b" "c")))))
         (migrated (restore-v0-to-v1 header rows)))
    (is (same (getf migrated :header)
              (list :version 1 :id "identity" :created-at 1 :cwd "/work"
                    :is-seeded nil :delegation-depth 0)))
    (is (eql 0 (getf migrated :inherited-event-count)))
    (is (same (getf migrated :events)
              (vector (nth 0 rows) (nth 1 rows)
                      (list :type :assistant/chunk :seq 2 :time 4
                            :data (list :turn 1 :step 1
                                        :chunk (list :type :text-delta :index 0 :text "a")))
                      (list :type :assistant/chunk :seq 3 :time 5
                            :data (list :turn 1 :step 1
                                        :chunk (list :type :text-delta :index 0 :text "b")))
                      (list :type :assistant/chunk :seq 4 :time 6
                            :data (list :turn 1 :step 1
                                        :chunk (list :type :text-delta :index 0 :text "c"))))))))

(test expands-an-unrecognized-compact-run-through-the-identity-stage
  (let* ((stage (migration-stage "generic-run" :source-kind :transformed))
         (source (list :type :feedback/record :seq 0 :time 2 :data (list :text "retained")))
         (run (make-session-format-event-run
               :run-type :test-run :first-seq 0 :event-count 1
               :expand (lambda () (vector source))))
         (output (make-session-format-event-collector)))
    (funcall (session-format-migration-stage-transform-run stage) run output)
    (is (same (session-format-event-collector-values output) (vector source)))))

(test accepts-an-inherited-delivery-marker-for-its-source-generation
  (let* ((source-header (list :version 0 :id "child" :created-at 1
                              :parent-session "parent" :is-seeded t :delegation-depth 0))
         (stage (migration-stage "child" :source-header source-header
                                 :source-inherited-event-count 2))
         (marker (list :type :session-log-deepseek/delivery-accepted :seq 1 :time 2
                       :data (list :session-id "parent" :through-seq 0)))
         (output (make-session-format-event-collector)))
    (funcall (session-format-migration-stage-transform-event stage) marker output)
    (is (same (session-format-event-collector-values output) (vector marker)))))

(test recovers-only-the-complete-row-prefix-and-refuses-a-later-committing-turn-end
  (let* ((header (list :type :session :version 0 :id "recoverable" :created-at 1
                       :delegation-depth 0))
         (prefix (list (list :type :turn/start :seq 0 :time 2 :data (list :turn 1))
                       (list :type :turn/end :seq 1 :time 3
                             :data (list :turn 1 :reason (list :kind :completed)))))
         (bad-row (list :type :text-chunks :seq0 7 :time0 4
                        :data (list :turn 2 :step 0 :index 0
                                    :dt (vector 1) :texts (vector "x" "y")))))
    (is (same (restore-v0-to-v1 header (append prefix (list bad-row)) :recoverable)
              (restore-v0-to-v1 header prefix)))
    (is (signalled-with
         "seq gap"
         (lambda ()
           (restore-v0-to-v1 header
                             (append prefix
                                     (list bad-row
                                           (list :type :turn/end :seq 2 :time 6
                                                 :data (list :turn 2
                                                             :reason (list :kind :interrupted)))))
                             :recoverable))))))

(test requires-canonical-delegation-depth-and-decodes-source-event-ranges-without-mutating-rows
  (let* ((incomplete (list :type :session :version 0 :id "old" :created-at 1))
         (header (append (copy-list incomplete) (list :delegation-depth 0)))
         (source-event-row (list :type :assistant/message :seq 3 :time 5
                                 :source-event-seqs (vector (vector 0 2)) :surface-op :append
                                 :data (list :turn 1 :step 1
                                             :message (list :id "message" :role :assistant
                                                            :content (vector)
                                                            :source (list :kind :model
                                                                          :provider "test"
                                                                          :model "test")))))
         (rows (list (list :type :turn/start :seq 0 :time 2 :data (list :turn 1))
                     (list :type :step/start :seq 1 :time 3 :data (list :turn 1 :step 1))
                     (list :type :assistant/chunk :seq 2 :time 4
                           :data (list :turn 1 :step 1
                                       :chunk (list :type :text-delta :index 0 :text "x")))
                     source-event-row))
         (migrated (restore-v0-to-v1 header rows)))
    (is (signalled-with "delegation-depth"
                        (lambda () (restore-v0-to-v1 incomplete rows))))
    (is (eql 0 (getf (getf migrated :header) :delegation-depth)))
    (is (same (getf (aref (getf migrated :events) 3) :source-event-seqs) (vector 0 1 2)))
    (is (same (getf source-event-row :source-event-seqs) (vector (vector 0 2))))
    (is (same (getf migrated :header)
              (list :version 1 :id "old" :created-at 1 :is-seeded nil :delegation-depth 0)))))

(test refuses-v1-only-generation-fields-in-v0-and-accepts-them-in-v1
  (let* ((marker (list :type :session-log-deepseek/delivery-accepted :seq 1 :time 2
                       :data (list :session-id "delivery" :through-seq 0
                                   :session-format-version 1)))
         (prefix (list :type :turn/start :seq 0 :time 1 :data (list :turn 1)))
         (v0 (list :type :session :version 0 :id "delivery" :created-at 1 :delegation-depth 0))
         (v1 (let ((copy (copy-list v0)))
               (setf (getf copy :version) 1)
               copy)))
    (is (signalled-with "session-format-version"
                        (lambda () (restore-v0-to-v1 v0 (list prefix marker)))))
    (is (same (getf (restore-v1 v1 (list prefix marker)) :events) (vector prefix marker)))))

(test does-not-synthesize-over-an-explicitly-invalid-retry-id
  (let* ((header (list :type :session :version 0 :id "retry" :created-at 1
                       :delegation-depth 0))
         (rows (list (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
                     (list :type :step/start :seq 1 :time 2 :data (list :turn 1 :step 1))
                     (list :type :request/header :seq 2 :time 3
                           :data (list :header (list :config (list :provider "p" :model "m"))
                                       :reason :initial))
                     (list :type :llm/retry :seq 3 :time 4
                           :data (list :retry-id 'null :turn 1 :step 1 :provider "p"
                                       :mode :normal :policy-key "k" :retry 1
                                       :max-retries 1 :delay-ms 0
                                       :failure (list :message "retry" :code "SERVER"))))))
    (is (signalled-with "retryId" (lambda () (restore-v0-to-v1 header rows))))
    (let ((stage (migration-stage "retry")))
      (flet ((retry (seq attempt)
               (list :type :llm/retry :seq seq :time (1+ seq)
                     :data (list :turn 1 :step 1 :provider "p" :mode :normal
                                 :policy-key "k" :retry attempt :max-retries 2
                                 :delay-ms 0
                                 :failure (list :message "retry" :code "SERVER")))))
        (is (same (getf (getf (aref (transform-one stage (retry 0 1)) 0) :data) :retry-id)
                  "legacy-retry:retry:0"))
        (is (same (getf (getf (aref (transform-one stage (retry 1 2)) 0) :data) :retry-id)
                  "legacy-retry:retry:0"))))))

(test normalizes-legacy-compaction-names-and-assigns-one-deterministic-id
  (let* ((stage (migration-stage "compact"))
         (rows (list
                (list :type :compaction/start :seq 0 :time 1 :data (list :turn 'null))
                (list :type :compaction/summary :seq 1 :time 2
                      :data (list :summary (vector (list :type :text :text "summary"))
                                  :shadowed-range (list :start 0 :end 0)
                                  :shadowed-seqs (vector 0) :shadowed-token-count 0
                                  :provider "p" :model "m"))
                (list :type :compaction/prune :seq 2 :time 3
                      :data (list :shadowed-range (list :start 0 :end 0)
                                  :shadowed-seqs (vector 0) :shadowed-token-count 1))
                (list :type :user/message :seq 3 :time 4
                      :source-event-seqs (vector 0 1)
                      :surface-op (list :op :replace :start 0 :end 0)
                      :data (list :id "checkpoint" :role :user
                                  :content (vector (list :type :text :text "summary"))
                                  :source (list :kind :plugin :plugin "compact")))
                (list :type :compaction/end :seq 4 :time 5 :data (list :turn 'null)))))
    (let ((migrated (map 'vector (lambda (row) (aref (transform-one stage row) 0)) rows)))
      (is (same (%transformed-compaction-ids migrated)
                (list "legacy-compaction:compact:0"
                      "legacy-compaction:compact:0"
                      nil
                      "legacy-compaction:compact:0"
                      "legacy-compaction:compact:0")))
      (let* ((historical (mapcar (lambda (row)
                                   (let ((copy (copy-list row)))
                                     (setf (getf copy :type)
                                           (case (getf row :type)
                                             (:compaction/start :compact/start)
                                             (:compaction/summary :compact/summary)
                                             (:compaction/end :compact/end)
                                             (:compaction/prune :compact/prune)
                                             (t (getf row :type))))
                                     copy))
                                 rows))
             (historical-stage (migration-stage "compact"))
             (historical-migrated
               (map 'vector (lambda (row) (aref (transform-one historical-stage row) 0))
                    historical)))
        (is (same historical-migrated migrated))))
    (let ((reset (migration-stage "compact")))
      (is (signalled-with "compactionId"
                          (lambda ()
                            (transform-one reset
                                           (list :type :compaction/start :seq 0 :time 1
                                                 :data (list :turn 'null
                                                             :compaction-id 'null))))))
      (transform-one reset (nth 0 rows))
      (is (eq :feedback/record
              (getf (aref (transform-one reset
                                         (list :type :feedback/record :seq 1 :time 2
                                               :data (list :text "kept")))
                          0)
                    :type)))
      (transform-one reset (list :type :session/end-seed :seq 2 :time 3
                                 :data +empty-object+))
      (is (signalled-with "compaction-id"
                          (lambda ()
                            (transform-one reset
                                           (let ((copy (copy-list (nth 1 rows))))
                                             (setf (getf copy :seq) 3)
                                             copy))))))))

(test preserves-a-complete-canonical-multi-owner-log-except-for-header-version
  (let* ((physical-header (list :type :session :version 0 :id "full-identity" :created-at 1
                                :cwd "/work" :delegation-depth 0))
         (rows (list
                (list :type :turn/start :seq 0 :time 1 :data '(:turn 1))
                (list :type :user/message :seq 1 :time 2 :surface-op :append
                      :data '(:id "human" :role :user
                              :content #((:type :text :text "hello")) :source (:kind :user)))
                (list :type :step/start :seq 2 :time 3 :data '(:turn 1 :step 1))
                (list :type :assistant/chunk :seq 3 :time 4
                      :data '(:turn 1 :step 1
                              :chunk (:type :text-delta :index 0 :text "hello")))
                (list :type :assistant/message :seq 4 :time 5 :source-event-seqs #(3)
                      :surface-op :append
                      :data '(:turn 1 :step 1
                              :message (:id "assistant" :role :assistant
                                        :content #((:type :text :text "hello")
                                                   (:type :tool-call :id "call" :name "read"
                                                    :arguments "{}"))
                                        :source (:kind :model :provider "mock" :model "mock"))))
                (list :type :tool/call :seq 5 :time 6
                      :data '(:turn 1 :step 1 :call-id "call" :name "read" :arguments "{}"))
                (list :type :tool/result :seq 6 :time 7 :source-event-seqs #(5)
                      :surface-op :append
                      :data '(:turn 1 :step 1
                              :message (:id "result" :role :user
                                        :content #((:type :tool-result :tool-call-id "call"
                                                    :content #((:type :text :text "ok"))
                                                    :is-error nil))
                                        :source (:kind :tool :call-id "call"))
                              :meta (:opaque (:seq 999))))
                (list :type :tool/code-dispatch-start :seq 7 :time 8
                      :data '(:root-call-id "root" :parent-call-id "root" :sub-call-id "sub"
                              :name "read" :arguments (:opaque #(1))))
                (list :type :tool/code-dispatch :seq 8 :time 9
                      :data '(:root-call-id "root" :parent-call-id "root" :sub-call-id "sub"
                              :name "read" :arguments (:opaque #(1))
                              :is-error nil :content #()))
                (list :type :step/end :seq 9 :time 10 :data '(:turn 1 :step 1))
                (list :type :session/title :seq 10 :time 11
                      :data '(:title "Title" :message-seqs #(1) :source (:kind :fallback)))
                (list :type :command/run :seq 11 :time 12
                      :data '(:command-id "command" :name "compact" :source (:kind :user)))
                (list :type :feedback/record :seq 12 :time 13 :data '(:text "feedback"))
                (list :type :command/done :seq 13 :time 14
                      :data '(:command-id "command" :kind :success :source-event-seq 12))
                (list :type :compaction/start :seq 14 :time 15
                      :data '(:compaction-id "compact" :source-command-id "command" :turn 1))
                (list :type :compaction/summary :seq 15 :time 16
                      :data '(:compaction-id "compact" :source-command-id "command"
                              :summary #((:type :text :text "summary"))
                              :shadowed-range (:start 1 :end 6) :shadowed-seqs #(1 4 6)
                              :shadowed-token-count 10 :provider "mock" :model "mock"
                              :raw-output #((:type :text :text "summary")) :llm-stream-call t))
                (list :type :user/message :seq 16 :time 17 :source-event-seqs #(1 4 6)
                      :surface-op '(:op :replace :start 1 :end 6)
                      :data '(:id "checkpoint" :role :user
                              :content #((:type :text :text "summary"))
                              :source (:kind :plugin :plugin "compact"
                                       :compaction-id "compact" :source-command-id "command")))
                (list :type :compaction/end :seq 17 :time 18
                      :data '(:compaction-id "compact" :source-command-id "command" :turn 1))
                (list :type :session-log-deepseek/delivery-accepted :seq 18 :time 19
                      :data '(:session-id "full-identity" :through-seq 17))
                (list :type :turn/end :seq 19 :time 20
                      :data '(:turn 1 :reason (:kind :completed)))))
         (migrated (restore-v0-to-v1 physical-header rows)))
    (is (same (getf migrated :header)
              (list :version 1 :id "full-identity" :created-at 1 :cwd "/work"
                    :is-seeded nil :delegation-depth 0)))
    (is (eql 0 (getf migrated :inherited-event-count)))
    (is (same (getf migrated :events) (coerce rows 'vector)))))

(test keeps-the-v1-physical-codec-vocabulary-neutral-for-growth-and-freeze
  (let* ((physical-header (list :type :session :version 1 :id "ordinary-growth"
                                :created-at 1 :delegation-depth 0))
         (ordinary (list :type :ordinary/post-v1 :seq 0 :time 1 :data (list :required t)))
         (decoder (funcall (session-format-codec-create-decoder
                            released-v1-session-format-codec)
                           physical-header :strict))
         (events (make-session-format-event-collector)))
    (funcall (session-format-artifact-decoder-decode-row decoder) ordinary events)
    (let* ((decoded (list :header (session-format-artifact-decoder-header decoder)
                          :inherited-event-count
                          (funcall (session-format-artifact-decoder-finish decoder) events)
                          :events (session-format-event-collector-values events)))
           (generated-current-types
             (lambda (type) (or (v0-event-type-p type) (eq type :ordinary/post-v1)))))
      (is (same (getf decoded :events) (vector ordinary)))
      (is (not (find :ordinary/post-v1 +released-v0-event-types+)))
      (is (finishes (restore-released-v1-artifact decoded generated-current-types)))
      (is (finishes (restore-released-v1-artifact decoded generated-current-types)))
      (let* ((extended-decoder (funcall (session-format-codec-create-decoder
                                         released-v1-session-format-codec)
                                        physical-header :strict))
             (extended-events (make-session-format-event-collector)))
        (funcall (session-format-artifact-decoder-decode-row extended-decoder)
                 (list :type :turn/start :seq 0 :time 1
                       :data (list :turn 1 :post-release-member t))
                 extended-events)
        (let ((extended (list :header (session-format-artifact-decoder-header extended-decoder)
                              :inherited-event-count
                              (funcall (session-format-artifact-decoder-finish extended-decoder)
                                       extended-events)
                              :events (session-format-event-collector-values extended-events))))
          (is (same (getf extended :events)
                    (vector (list :type :turn/start :seq 0 :time 1
                                  :data (list :turn 1 :post-release-member t)))))
          (is (finishes (restore-released-v1-artifact extended generated-current-types))))))))

;;; ---------------------------------------------------------------------------
;;; Defects the released v1-to-v2 port surfaced
;;; ---------------------------------------------------------------------------
;;; Each case below pins behavior the original already had and this port had lost.
;;; The v1-to-v2 port found the first while it was reading its own logs; comparing
;;; this file's array and index reads against the original found the rest.  None of
;;; them is reachable from the released specs' fixtures, which is why the suite
;;; passed without them.

(test a-finish-chunk-is-accepted-for-every-enumerated-reason
  ;; The lost behavior was `kind must be a non-empty string': neither enumerated
  ;; branch left the function, so the non-empty-string test below them ran over a
  ;; keyword kind, which this port's reader makes of every kind it enumerates.
  (dolist (kind '(:stop :tool-calls :max-tokens))
    (finishes (assert-released-event-payload
               (v0-event :assistant/chunk 0
                         (list :turn 1 :step 1
                               :chunk (list :type :finish :reason (list :kind kind))))
               1)))
  (finishes (assert-released-event-payload
             (v0-event :assistant/chunk 0
                       (list :turn 1 :step 1
                             :chunk (list :type :finish
                                          :reason (list :kind :aborted
                                                        :failure (list :message "stopped"
                                                                       :code "ABORTED")))))
             1))
  ;; A kind the vocabulary does not name arrives as the string it was read as, and
  ;; is admitted exactly as the original admits it.
  (finishes (assert-released-event-payload
             (v0-event :assistant/chunk 0
                       (list :turn 1 :step 1
                             :chunk (list :type :finish :reason (list :kind "something-else"))))
             1))
  ;; The exactness of an enumerated reason's member set is still enforced.
  (is (signalled-with "unexpected member"
                      (lambda ()
                        (assert-released-event-payload
                         (v0-event :assistant/chunk 0
                                   (list :turn 1 :step 1
                                         :chunk (list :type :finish
                                                      :reason (list :kind :stop :extra 1))))
                         1)))))

(test a-replacement-cites-its-shadowed-nodes-as-a-json-array
  ;; `Array.isArray(x) ? x : []' is %ARRAY-P here: the member is a JSON array, a
  ;; general vector.  A list read through DOLIST signalled a type error where the
  ;; original's own refusal belongs, and a member that is not an array has to read
  ;; as the empty set rather than as an empty list of its own.
  (labels ((build (source-event-seqs)
             (let ((replacement (surface-event :user/message 2 '(:source (:kind :user))
                                               :surface-op '(:start 0 :end 1))))
               (when source-event-seqs
                 (setf (getf replacement :source-event-seqs) source-event-seqs))
               (list :header (header-with 1)
                     :inherited-event-count 0
                     :events (vector
                              (surface-event :user/message 0 '(:source (:kind :user))
                                             :surface-op :append)
                              (surface-event :user/message 1 '(:source (:kind :user))
                                             :surface-op :append)
                              replacement)))))
    (finishes (assert-released-artifact-relationships (build #(0 1))))
    (is (signalled-with "omit a shadowed surface node"
                        (lambda () (assert-released-artifact-relationships (build #(0))))))
    (is (signalled-with "omit a shadowed surface node"
                        (lambda () (assert-released-artifact-relationships (build nil)))))
    (is (signalled-with "omit a shadowed surface node"
                        (lambda () (assert-released-artifact-relationships (build '(0 1))))))))

(test a-replacement-range-must-be-on-the-current-surface
  ;; `indexOf' answers -1 for a node the span does not hold where POSITION answers
  ;; NIL, so the range test has to refuse an absent end rather than compare NIL as
  ;; a number, which signalled a type error in the refusal's place.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (surface-event :user/message 0 '(:source (:kind :user))
                                                :surface-op :append)
                                 (surface-event :user/message 1 '(:source (:kind :user))
                                                :surface-op '(:start 0 :end 9)
                                                :source-event-seqs #(0))))))
    (is (signalled-with "replacement range is not on the current surface"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test an-extension-step-event-does-not-end-the-walk
  ;; `assistant/attempt' is a later generation's step event: the walk checks that
  ;; it sits inside the open step and moves on to the events after it.  A `return'
  ;; there left the LOOP rather than the per-event block, so every event after the
  ;; first attempt went unvalidated.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :step/start 1 '(:turn 1 :step 1))
                                 (rel-event :assistant/attempt 2 '(:turn 1 :step 1))
                                 (rel-event :turn/end 3 '(:turn 5))))))
    (is (signalled-with "has no matching open turn"
                        (lambda ()
                          (assert-released-artifact-relationships
                           artifact (list :step-events '(:assistant/attempt))))))))

(test a-title-cites-its-message-seqs-as-a-json-array
  ;; `messageSeqs' is a JSON array — a general vector — and the original walked it
  ;; with `for ... of'.  A list read through DOLIST signalled a type error where
  ;; the citation rule belongs.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (surface-event :user/message 0
                                                '(:source (:kind :user)
                                                  :content #((:type :text :text "hi")))
                                                :surface-op :append)
                                 (rel-event :session/title 1
                                            '(:message-seqs #(0)
                                              :source (:kind :model)))))))
    (finishes (assert-released-artifact-relationships artifact))))

(test an-empty-message-seq-array-is-empty
  ;; The emptiness test read `(NULL SEQS)', which an empty vector is not: a user
  ;; title citing nothing was refused as if it cited something.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :session/title 0
                                                   '(:message-seqs #()
                                                     :source (:kind :user)))))))
    (finishes (assert-released-artifact-relationships artifact))))

(test a-message-seq-the-log-does-not-hold-is-the-refusal
  ;; `events[seq]' answers `undefined' past the end of the log; AREF raised a
  ;; bounds error where the citation rule is the refusal that names the link.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector (rel-event :session/title 0
                                                   '(:message-seqs #(7)
                                                     :source (:kind :model)))))))
    (is (signalled-with "must cite earlier human user/message events"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test a-title-request-frames-the-messages-it-cites
  ;; The framed text is `JSON.stringify' of the cited messages, which is a JSON
  ;; array and therefore a general vector: a LIST reached the writer as an object
  ;; whose first element was a key, so every title request citing anything
  ;; signalled instead of being compared.
  (flet ((artifact (framed-text)
           (list :header (header-with 1)
                 :inherited-event-count 0
                 :events (vector
                          (surface-event :user/message 0
                                         '(:source (:kind :user)
                                           :content #((:type :text :text "hi")))
                                         :surface-op :append)
                          (rel-event :session/title-llm-request 1
                                     (list :message-seqs #(0)
                                           :messages
                                           (vector (list :role :user
                                                         :content (vector (list :type :text
                                                                                :text framed-text))
                                                         :source (list :kind :plugin
                                                                       :plugin "dsh-session-title-llm")))))))))
    (let ((expected (format nil "Generate the session title from this JSON array of human messages:~%~a"
                            (eikonal.harness.util.json:json-stringify (vector (list :seq 0 :text "hi"))))))
      (finishes (assert-released-artifact-relationships (artifact expected)))
      (is (signalled-with "messages do not represent messageSeqs"
                          (lambda () (assert-released-artifact-relationships (artifact "wrong")))))
      ;; A preserved source-sequence text is not re-derived, so any framed text is
      ;; admitted then.
      (finishes (assert-released-artifact-relationships
                 (artifact "wrong") (list :preserved-source-title-request-text t))))))

(test a-shadowed-range-not-on-the-surface-is-the-refusal
  ;; `surface.indexOf(x)' answers -1 for a node the span does not hold where
  ;; POSITION answers NIL, so the span test has to refuse an absent end rather than
  ;; compare NIL as a number, which signalled a type error in the refusal's place.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (surface-event :user/message 0
                                                '(:source (:kind :user))
                                                :surface-op :append)
                                 (rel-event :compaction/prune 1
                                            '(:shadowed-range (:start 9 :end 0)
                                              :shadowed-seqs #(9)))))))
    (is (signalled-with "do not name an exact current surface span"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test a-legacy-interrupted-turn-restart-reads-inserted-as-an-array
  ;; The allowance exists for a turn that was interrupted and restarted by a
  ;; spliced inbox entry, and it tests that entry's `inserted' with
  ;; `Array.isArray'.  A LIST test never holds a JSON array, so the restart was
  ;; never recognised and the walk refused a turn the original admits — but only
  ;; for a deployment that states the extension.
  (let ((artifact (list :header (header-with 1)
                        :inherited-event-count 0
                        :events (vector
                                 (rel-event :turn/start 0 '(:turn 1))
                                 (rel-event :step/start 1 '(:turn 1 :step 1))
                                 (rel-event :step/end 2 '(:turn 1 :step 1))
                                 (rel-event :agent/inbox/spliced 3
                                            '(:target :next-turn :inserted #(0)))
                                 (rel-event :turn/start 4 '(:turn 2))))))
    (finishes (assert-released-artifact-relationships
               artifact (list :legacy-interrupted-turn-restart t)))
    ;; Without the extension the restart is not allowed and the turn is refused,
    ;; which is what makes the case above about the guard rather than about
    ;; turn/start's own rule.
    (is (signalled-with "does not open expected turn"
                        (lambda () (assert-released-artifact-relationships artifact))))))

(test a-source-kind-a-later-generation-names-is-admitted
  ;; A source kind is a value the durable reader interns, and the v2 generation
  ;; names kinds the released inventory never did — `agent-message' is one — so the
  ;; switch's default arm has to admit an interned keyword, as the original admits
  ;; any non-empty string kind.  This is the arm every v2-to-v3 source passes.
  (finishes (eikonal.harness.session.session-format-v0-to-v1::%message-source-value
             (list :kind :agent-message) "user/message 2 source" 2 nil))
  ;; A kind that is neither a name nor a non-empty string is still refused.
  (is (signalled-with "kind must be a non-empty string"
                      (lambda ()
                        (eikonal.harness.session.session-format-v0-to-v1::%message-source-value
                         (list :kind 7) "user/message 2 source" 2 nil)))))

(test the-compact-plugin-source-is-named-by-its-string
  ;; `plugin' is a plugin name, not an interned discriminant, so the compact
  ;; plugin's two identifiers have to be allowed by a string comparison: an `EQ'
  ;; against a keyword never held, and every compact plugin source was therefore
  ;; refused for naming the identifiers its own shape requires.
  (finishes (eikonal.harness.session.session-format-v0-to-v1::%plugin-source-value
             (list :kind :plugin :plugin "compact"
                   :compaction-id "c" :source-command-id "s")
             "user/message 3 source"))
  (is (signalled-with "unexpected member"
                      (lambda ()
                        (eikonal.harness.session.session-format-v0-to-v1::%plugin-source-value
                         (list :kind :plugin :plugin "other" :compaction-id "c")
                         "user/message 3 source")))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'v0-to-v1-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: released v0/v1 Session format port~%" passed)
    (unless passed
      (error "The released v0/v1 Session format test suite failed."))
    passed))
