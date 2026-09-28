;;;; suite.lisp --- the suite, its helpers, and its entry point
;;;;
;;;; Port of the four released v0/v1 spec files (codec, validation,
;;;; relationships, legacy) to FiveAM.  Each case builds a physical header and
;;;; rows as plists — the same shape the released JSON decoder hands the codec —
;;;; and checks either the decoded artifact or the error the codec or validator
;;;; reports.

(in-package #:dsh.session.session-format-v0-to-v1/tests)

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
     (dsh.session.session-format-v0-to-v1::%legacy-goal-message-value
      (funcall message
               (format nil "<goal_state>~a</goal_state>"
                       (dsh.util.json:json-stringify
                        (list "cleared" ref "clearedAt" 7))))
      source "user/message 2"))
    (is (signalled-with
         "legacy goal content does not match its change"
         (lambda ()
           (dsh.session.session-format-v0-to-v1::%legacy-goal-message-value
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
