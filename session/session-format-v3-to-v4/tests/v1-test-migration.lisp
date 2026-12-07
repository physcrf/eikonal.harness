;;;; migration.lisp --- the released v1-to-v2 migration cases
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/tests/migration.spec.ts.
;;;;
;;;; The original's `stageHarness' and `migrateV1ToV2' are ported in `suite.lisp',
;;;; where the file header explains why the catalog harness is replaced by a
;;;; direct stage harness of the same shape.  Every case here runs end to end
;;;; through that harness.

(in-package #:eikonal.harness.session.session-format-v1-to-v2/tests)

(in-suite v1-to-v2-suite)

(defparameter +migration-message+
  '(:id "assistant-1" :role :assistant :content #((:type :text :text "hello"))
    :source (:kind :model :provider "mock" :model "mock"))
  "The assistant message the migration cases cite.")

(defparameter +migration-user-message+
  '(:id "user-1" :role :user :content #((:type :text :text "question"))
    :source (:kind :user))
  "The user message the legacy resume cases splice.")

(defun chunk (seq value &optional (turn 1) (step 1) (time (1+ seq)))
  "One `assistant/chunk' event carrying a delta or a finish."
  (v1-event :assistant/chunk seq time
            (list :turn turn :step step
                  :chunk (if (eq value :finish)
                             (list :type :finish :reason (list :kind :stop))
                             (list :type :text-delta :index 0 :text value)))))

(defun assistant-event (seq turn &optional source-event-seqs)
  "One `assistant/message' event at TURN, optionally citing SOURCE-EVENT-SEQS."
  (let ((event (v1-event :assistant/message seq (1+ seq)
                         (list :turn turn :step 1 :message +migration-message+))))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) source-event-seqs))
    (setf (getf event :surface-op) :append)
    event))

(defun pack (first-seq &key (event-count 1) (turn 1) (step 1) last-time stream)
  "One packed Assistant run, as the sibling codec would have decoded it."
  (packed-run :first-seq first-seq :event-count event-count
              :turn turn :step step
              :last-time (or last-time (1+ (+ first-seq event-count -1)))
              :stream stream))

;;; ---------------------------------------------------------------------------

(test v1-to-v2-migrates-one-exact-released-v1-header-without-reading-events
  (let ((header (v1-header :id "header-only")))
    (is (same (funcall (session-format-migration-migrate-header session-format-v1-to-v2)
                       header)
              (list :version 2 :id "header-only" :created-at 1
                    :is-seeded nil :delegation-depth 0))))
  (is (signalled-with
       "v1 header"
       (lambda ()
         (funcall (session-format-migration-migrate-header session-format-v1-to-v2)
                  (list :version 0 :id "header-only" :created-at 1
                        :is-seeded nil :delegation-depth 0))))))

(test v1-to-v2-validates-a-directly-decoded-source-before-transforming
  (let ((header (v1-header :id "source-validation")))
    (is (signalled-with
         "unknown event type"
         (lambda ()
           (migrate-v1-to-v2
            (v1-artifact header 0
                         (vector (v1-event :external/post-v1 0 1 nil)))))))
    (is (signalled-with
         "unexpected member"
         (lambda ()
           (migrate-v1-to-v2
            (v1-artifact header 0
                         (vector (v1-event :turn/start 0 1
                                           (list :turn 1 :post-release-member t))))))))))

(test v1-to-v2-refuses-an-assistant-chunk-envelope-with-an
  (flet ((reject (candidate fragment)
           (let ((harness (stage-harness :source-kind :transformed)))
             (is (signalled-with
                  fragment
                  (lambda ()
                    (funcall (session-format-migration-stage-transform-event
                              (getf harness :stage))
                             candidate (getf harness :output))))))))
    (reject (event-with (v1-event :assistant/chunk 0 1 +empty-object+) :extra t)
            "unexpected member extra")
    (reject (list :type :assistant/chunk :seq 0 :time 1)
            "lacks required member data")
    (reject (event-with (v1-event :assistant/chunk 0 1 +empty-object+) :ignorable nil)
            "ignorable must be true")))

(test v1-to-v2-checks-own-generation-delivery-markers-but-accepts-inherited
  (let ((own (stage-harness :id "child")))
    (is (signalled-with
         "wrong Session"
         (lambda ()
           (funcall (session-format-migration-stage-transform-event (getf own :stage))
                    (v1-event :session-log-deepseek/delivery-accepted 1 2
                              (list :session-id "other" :through-seq 0 :session-format-version 1))
                    (getf own :output))))))
  (let ((inherited (stage-harness :id "child" :seeded t :source-cut 2)))
    (funcall (session-format-migration-stage-transform-event (getf inherited :stage))
             (v1-event :session-log-deepseek/delivery-accepted 1 2
                       (list :session-id "parent" :through-seq 0 :session-format-version 1))
             (getf inherited :output))
    (is (same (session-format-event-collector-values (getf inherited :output))
              (vector (list :type :session-log-deepseek/delivery-accepted :seq 0 :time 2
                            :data (list :session-id "parent" :through-seq 0
                                        :session-format-version 1)))))))

(test v1-to-v2-expands-generic-runs-and-refuses-a-packed-run-split-by-the-cut
  (let ((generic (stage-harness :source-kind :transformed)))
    (let ((retained (v1-event :feedback/record 0 1 (list :text "retained"))))
      (funcall (session-format-migration-stage-transform-run (getf generic :stage))
               (generic-run 0 1 (lambda () (list retained)))
               (getf generic :output))
      (is (same (session-format-event-collector-values (getf generic :output))
                (vector retained)))))
  (let ((split (stage-harness :seeded t :source-cut 1)))
    (is (signalled-with
         "splits one Assistant attempt"
         (lambda ()
           (funcall (session-format-migration-stage-transform-run (getf split :stage))
                    (pack 0 :event-count 2 :last-time 2
                          :stream (list :type :text-chunks :time0 1 :index 0 :dt #(1)
                                        :texts #("a" "b")))
                    (getf split :output)))))))

(test v1-to-v2-coalesces-adjacent-packed-text-and-tool-call-runs
  (let ((text (stage-harness)))
    (funcall (session-format-migration-stage-transform-run (getf text :stage))
             (pack 0 :last-time 1
                   :stream (list :type :text-chunks :time0 1 :index 0 :dt #()
                                 :texts #("a")))
             (getf text :output))
    (funcall (session-format-migration-stage-transform-run (getf text :stage))
             (pack 1 :event-count 2 :last-time 4
                   :stream (list :type :text-chunks :time0 3 :index 0 :dt #(1)
                                 :texts #("b" "c")))
             (getf text :output))
    (funcall (session-format-migration-stage-finish (getf text :stage)) (getf text :output))
    (let ((stream (getf (getf (aref (session-format-event-collector-values (getf text :output)) 0)
                              :data) :stream)))
      (is (same stream
                (vector (list :type :text-chunks :time0 1 :index 0 :dt #(2 1)
                              :texts #("a" "b" "c")))))))
  (let ((tool (stage-harness)))
    (funcall (session-format-migration-stage-transform-event (getf tool :stage))
             (v1-event :assistant/chunk 0 1
                       (list :turn 1 :step 1
                             :chunk (list :type :tool-call-delta :index 0
                                          :id "call" :name "read"
                                          :arguments-delta "{")))
             (getf tool :output))
    (funcall (session-format-migration-stage-transform-run (getf tool :stage))
             (pack 1 :event-count 2 :last-time 3
                   :stream (list :type :tool-call-chunks :time0 2 :index 0
                                 :id "call" :name "read" :dt #(1) :args #("}" "!")))
             (getf tool :output))
    (funcall (session-format-migration-stage-finish (getf tool :stage)) (getf tool :output))
    (let ((stream (getf (getf (aref (session-format-event-collector-values (getf tool :output)) 0)
                              :data) :stream)))
      (is (same stream
                (vector (list :type :tool-call-chunks :time0 1 :index 0
                              :id "call" :name "read" :dt #(1 1) :args #("{" "}" "!"))))))))

(test v1-to-v2-keeps-incompatible-packed-records-and-attempt-groups-separate
  (let ((mismatched
          (list (list :index 1 :id "call" :name "read" :time0 2)
                (list :index 0 :id "other" :name "read" :time0 2)
                (list :index 0 :id "call" :name "write" :time0 2)
                (list :index 0 :id "call" :name "read" :time0 9007199254740991))))
    (loop for candidate in mismatched
          for index from 0
          do (let ((current (stage-harness)))
               (funcall (session-format-migration-stage-transform-run (getf current :stage))
                        (pack 0 :last-time (if (= index (1- (length mismatched)))
                                               -9007199254740991
                                               1)
                              :stream (list :type :tool-call-chunks :time0
                                            (if (= index (1- (length mismatched)))
                                                -9007199254740991
                                                1)
                                            :index 0 :id "call" :name "read"
                                            :dt #() :args #("a")))
                        (getf current :output))
               (funcall (session-format-migration-stage-transform-run (getf current :stage))
                        (pack 1 :last-time (getf candidate :time0)
                              :stream (list :type :tool-call-chunks :time0 (getf candidate :time0)
                                            :index (getf candidate :index)
                                            :id (getf candidate :id)
                                            :name (getf candidate :name)
                                            :dt #() :args #("b")))
                        (getf current :output))
               (funcall (session-format-migration-stage-finish (getf current :stage))
                        (getf current :output))
               (is (= (length (getf (getf (aref (session-format-event-collector-values
                                                 (getf current :output)) 0) :data) :stream))
                      2)))))
  (let ((groups (stage-harness)))
    (funcall (session-format-migration-stage-transform-run (getf groups :stage))
             (pack 0 :last-time 1
                   :stream (list :type :text-chunks :time0 1 :index 0 :dt #()
                                 :texts #("a")))
             (getf groups :output))
    (funcall (session-format-migration-stage-transform-run (getf groups :stage))
             (pack 1 :step 2 :last-time 2
                   :stream (list :type :text-chunks :time0 2 :index 0 :dt #()
                                 :texts #("b")))
             (getf groups :output))
    (funcall (session-format-migration-stage-finish (getf groups :stage)) (getf groups :output))
    (is (= (length (session-format-event-collector-values (getf groups :output))) 2))))

(test v1-to-v2-copies-incompatible-accumulator-records-behind-an-owned-prefix
  (let ((text (stage-harness)))
    (funcall (session-format-migration-stage-transform-run (getf text :stage))
             (pack 0 :last-time 1
                   :stream (list :type :text-chunks :time0 1 :index 0 :dt #()
                                 :texts #("packed")))
             (getf text :output))
    (funcall (session-format-migration-stage-transform-event (getf text :stage))
             (v1-event :assistant/chunk 1 2 (list :turn 1 :step 1
                                                  :chunk (list :type :text-delta :index 1
                                                               :text "a")))
             (getf text :output))
    (funcall (session-format-migration-stage-transform-event (getf text :stage))
             (v1-event :assistant/chunk 2 3 (list :turn 1 :step 1
                                                  :chunk (list :type :text-delta :index 1
                                                               :text "b")))
             (getf text :output))
    (funcall (session-format-migration-stage-transform-run (getf text :stage))
             (pack 3 :last-time 4
                   :stream (list :type :reasoning-chunks :time0 4 :index 0 :dt #()
                                 :texts #("flush")))
             (getf text :output))
    (funcall (session-format-migration-stage-finish (getf text :stage)) (getf text :output))
    (is (= (length (getf (getf (aref (session-format-event-collector-values (getf text :output)) 0)
                              :data) :stream))
           3)))
  (let ((tool (stage-harness)))
    (funcall (session-format-migration-stage-transform-run (getf tool :stage))
             (pack 0 :last-time 1
                   :stream (list :type :tool-call-chunks :time0 1 :index 0
                                 :id "call" :dt #() :args #("a")))
             (getf tool :output))
    (funcall (session-format-migration-stage-transform-event (getf tool :stage))
             (v1-event :assistant/chunk 1 2 (list :turn 1 :step 1
                                                  :chunk (list :type :tool-call-delta :index 0
                                                               :id "other" :arguments-delta "b")))
             (getf tool :output))
    (funcall (session-format-migration-stage-transform-run (getf tool :stage))
             (pack 2 :last-time 3
                   :stream (list :type :text-chunks :time0 3 :index 0 :dt #()
                                 :texts #("flush")))
             (getf tool :output))
    (funcall (session-format-migration-stage-finish (getf tool :stage)) (getf tool :output))
    (is (= (length (getf (getf (aref (session-format-event-collector-values (getf tool :output)) 0)
                              :data) :stream))
           3))))

(test v1-to-v2-separates-a-terminal-packed-successor-and-a-message-from-another-attempt
  (let ((terminal (stage-harness)))
    (funcall (session-format-migration-stage-transform-event (getf terminal :stage))
             (v1-event :assistant/chunk 0 1 (list :turn 1 :step 1
                                                  :chunk (list :type :finish
                                                               :reason (list :kind :stop))))
             (getf terminal :output))
    (funcall (session-format-migration-stage-transform-run (getf terminal :stage))
             (pack 1 :last-time 2
                   :stream (list :type :text-chunks :time0 2 :index 0 :dt #()
                                 :texts #("next")))
             (getf terminal :output))
    (funcall (session-format-migration-stage-finish (getf terminal :stage)) (getf terminal :output))
    (is (= (length (session-format-event-collector-values (getf terminal :output))) 2)))
  (let ((message-mismatch (stage-harness)))
    (funcall (session-format-migration-stage-transform-event (getf message-mismatch :stage))
             (v1-event :assistant/chunk 0 1 (list :turn 1 :step 1
                                                  :chunk (list :type :text-delta :index 0
                                                               :text "partial")))
             (getf message-mismatch :output))
    (funcall (session-format-migration-stage-transform-event (getf message-mismatch :stage))
             (assistant-event 1 2)
             (getf message-mismatch :output))
    (is (= (length (session-format-event-collector-values (getf message-mismatch :output))) 2))))

(test v1-to-v2-settles-incremental-attempts-and-rejects-ambiguous-streamed-input
  (let* ((header (v1-header :id "streaming"))
         (restarted
           (migrate-v1-to-v2
            (v1-artifact header 0
                         (vector (v1-event :turn/start 0 1 (list :turn 1))
                                 (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                 (chunk 2 "first")
                                 (chunk 3 :finish)
                                 (chunk 4 "second")
                                 (v1-event :step/end 5 6 (list :turn 1 :step 1))
                                 (v1-event :turn/end 6 7
                                           (list :turn 1 :reason (list :kind :completed))))))))
    (is (= (loop for event across (getf restarted :events)
                 count (eq (getf event :type) :assistant/attempt))
           2)))
  (let ((header (v1-header :id "streaming")))
    (is (signalled-with "does not cite"
                        (lambda ()
                          (migrate-v1-to-v2
                           (v1-artifact header 0 (vector (chunk 0 "partial")
                                                         (assistant-event 1 1)))))))
    (is (signalled-with "complete ordered attempt"
                        (lambda ()
                          (migrate-v1-to-v2
                           (v1-artifact header 0 (vector (chunk 0 "partial")
                                                         (assistant-event 1 1 (vector 1))))))))
    (is (signalled-with "unknown event type"
                        (lambda ()
                          (migrate-v1-to-v2
                           (v1-artifact header 0 (vector (v1-event :external/unknown 0 1 nil))))))))
  (let ((seeded-header (v1-header :id "streaming" :seeded t :parent "parent")))
    (is (same (getf (migrate-v1-to-v2 (v1-artifact seeded-header 0 #())) :events)
              (vector (list :type :session/end-seed :seq 0 :time 1
                            :data (list :inherited t)))))
    (is (same (aref (getf (migrate-v1-to-v2 (v1-artifact seeded-header 0
                                                        (vector (v1-event :turn/start 0 2
                                                                          (list :turn 1)))))
                          :events) 0)
              (list :type :session/end-seed :seq 0 :time 2 :data (list :inherited t))))
    (is (signalled-with "splits one Assistant attempt"
                        (lambda ()
                          (migrate-v1-to-v2
                           (v1-artifact seeded-header 1
                                        (vector (chunk 0 "partial")
                                                (assistant-event 1 1 (vector 0))))))))))

(test v1-to-v2-splits-a-legacy-goal-mutation-from-its-preserved-message
  (let* ((change (list :kind :goal/change :version 1 :operation :create
                       :goal (list :id "goal-1" :revision 1 :objective "finish"
                                   :phase :active :max-goal-rounds 2)
                       :rounds-started 0 :created-at 1 :updated-at 1))
         (payload (list "goal" (getf change :goal)
                        "roundsStarted" (getf change :rounds-started)
                        "createdAt" (getf change :created-at)
                        "updatedAt" (getf change :updated-at)))
         (source (v1-artifact (v1-header :id "legacy-goal") 0
                              (vector (let ((event (v1-event :user/message 0 1
                                                             (list :id "goal-message" :role :user
                                                                   :content (vector (list :type :text
                                                                                          :text (format nil "<goal_state>~a</goal_state>"
                                                                                                        (eikonal.harness.util.json:json-stringify payload))))
                                                                   :source (list :kind :goal :goal-id "goal-1"
                                                                                 :revision 1 :round 0
                                                                                 :change change)))))
                                       (setf (getf event :surface-op) :append)
                                       event))))
         (migrated (migrate-v1-to-v2 source)))
    (is (same (getf (aref (getf migrated :events) 0) :data) change))
    (is (same (getf (getf (aref (getf migrated :events) 1) :data) :source)
              (list :kind :plugin :plugin "goal")))))

(test v1-to-v2-closes-the-prior-turn-for-the-bounded-legacy-resume-pattern
  (let* ((source (v1-artifact (v1-header :id "legacy-turn") 0
                              (vector (v1-event :turn/start 0 1 (list :turn 1))
                                      (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                      (v1-event :step/end 2 3 (list :turn 1 :step 1))
                                      (v1-event :agent/inbox/spliced 3 4
                                                (list :target :next-turn :start 0
                                                      :inserted (vector +migration-user-message+)))
                                      (v1-event :turn/start 4 5 (list :turn 2))
                                      (v1-event :turn/end 5 6
                                                (list :turn 2 :reason (list :kind :completed))))))
         (migrated (migrate-v1-to-v2 source)))
    (is (same (event-types migrated)
              (vector :turn/start :step/start :step/end :agent/inbox/spliced
                      :turn/end :turn/start :turn/end)))
    (is (same (getf (aref (getf migrated :events) 4) :data)
              (list :turn 1 :reason (list :kind :interrupted)))))
  (let* ((source (v1-artifact (v1-header :id "legacy-turn") 0
                              (vector (v1-event :turn/start 0 1 (list :turn 1))
                                      (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                      (v1-event :step/end 2 3 (list :turn 1 :step 1))
                                      (v1-event :agent/inbox/spliced 3 4
                                                (list :target :next-turn :start 0
                                                      :inserted #()))
                                      (v1-event :turn/start 4 5 (list :turn 2))
                                      (v1-event :turn/end 5 6
                                                (list :turn 2 :reason (list :kind :completed)))))))
    (is (signalled-with "turn/start 2"
                        (lambda () (migrate-v1-to-v2 source))))))

(test v1-to-v2-embeds-an-interleaved-successful-stream-and-remaps-survivors
  (let* ((source (v1-artifact (v1-header :id "v1-success") 0
                              (vector (v1-event :turn/start 0 100 (list :turn 1))
                                      (v1-event :step/start 1 101 (list :turn 1 :step 1))
                                      (v1-event :assistant/chunk 2 110
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :text-delta :index 0
                                                                   :text "hello")))
                                      (v1-event :feedback/record 3 111 (list :text "interleaved"))
                                      (v1-event :assistant/chunk 4 120
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :stop))))
                                      (let ((event (v1-event :assistant/message 5 121
                                                             (list :turn 1 :step 1
                                                                   :message +migration-message+))))
                                        (setf (getf event :source-event-seqs) (vector 2 4))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :step/end 6 122 (list :turn 1 :step 1))
                                      (v1-event :turn/end 7 123
                                                (list :turn 1 :reason (list :kind :completed)))
                                      (v1-event :command/run 8 124
                                                (list :command-id "command-1" :name "inspect"
                                                      :source (list :kind :user)))
                                      (v1-event :command/done 9 125
                                                (list :command-id "command-1" :kind :success
                                                      :source-event-seq 5)))))
         (migrated (migrate-v1-to-v2 source)))
    (is (same migrated
              (list :header (list :version 2 :id "v1-success" :created-at 1
                                  :is-seeded nil :delegation-depth 0)
                    :inherited-event-count 0
                    :events (vector
                             (v1-event :turn/start 0 100 (list :turn 1))
                             (v1-event :step/start 1 101 (list :turn 1 :step 1))
                             (v1-event :feedback/record 2 111 (list :text "interleaved"))
                             (let ((event (v1-event :assistant/message 3 121
                                                    (list :turn 1 :step 1
                                                          :message +migration-message+
                                                          :stream (vector
                                                                   (list :type :text-chunks
                                                                         :time0 110 :index 0
                                                                         :dt #() :texts #("hello"))
                                                                   (list :type :chunk :time 120
                                                                         :chunk (list :type :finish
                                                                                      :reason (list :kind :stop))))))))
                               (setf (getf event :surface-op) :append)
                               event)
                             (v1-event :step/end 4 122 (list :turn 1 :step 1))
                             (v1-event :turn/end 5 123 (list :turn 1 :reason (list :kind :completed)))
                             (v1-event :command/run 6 124
                                       (list :command-id "command-1" :name "inspect"
                                             :source (list :kind :user)))
                             (v1-event :command/done 7 125
                                       (list :command-id "command-1" :kind :success
                                             :source-event-seq 3))))))))

(test v1-to-v2-retains-a-failed-no-output-attempt-without-a-surface-message
  (let* ((failure (list :message "provider failed" :code "PROVIDER_ERROR"))
         (source (v1-artifact (v1-header :id "v1-failed") 0
                              (vector (v1-event :turn/start 0 100 (list :turn 1))
                                      (v1-event :step/start 1 101 (list :turn 1 :step 1))
                                      (v1-event :assistant/chunk 2 110
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :text-delta :index 0
                                                                   :text "partial")))
                                      (v1-event :assistant/chunk 3 120
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :error
                                                                                 :failure failure))))
                                      (v1-event :step/end 4 121 (list :turn 1 :step 1))
                                      (v1-event :turn/end 5 122
                                                (list :turn 1 :reason (list :kind :error
                                                                             :error failure))))))
         (migrated (migrate-v1-to-v2 source)))
    (is (same migrated
              (list :header (list :version 2 :id "v1-failed" :created-at 1
                                  :is-seeded nil :delegation-depth 0)
                    :inherited-event-count 0
                    :events (vector
                             (v1-event :turn/start 0 100 (list :turn 1))
                             (v1-event :step/start 1 101 (list :turn 1 :step 1))
                             (v1-event :assistant/attempt 2 120
                                       (list :turn 1 :step 1
                                             :stream (vector
                                                      (list :type :text-chunks :time0 110 :index 0
                                                            :dt #() :texts #("partial"))
                                                      (list :type :chunk :time 120
                                                            :chunk (list :type :finish
                                                                         :reason (list :kind :error
                                                                                       :failure failure))))))
                             (v1-event :step/end 3 121 (list :turn 1 :step 1))
                             (v1-event :turn/end 4 122
                                       (list :turn 1 :reason (list :kind :error
                                                                    :error failure)))))))))

(test v1-to-v2-separates-an-unterminated-failed-prefix-from-a-retry
  (let* ((source (v1-artifact (v1-header :id "v1-retry-prefix") 0
                              (vector (v1-event :turn/start 0 100 (list :turn 1))
                                      (v1-event :step/start 1 101 (list :turn 1 :step 1))
                                      (v1-event :request/header 2 102
                                                (list :header (list :config (list :provider "mock"
                                                                                  :model "mock"))
                                                      :reason :initial))
                                      (v1-event :assistant/chunk 3 110
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :text-delta :index 0
                                                                   :text "partial")))
                                      (v1-event :llm/retry 4 120
                                                (list :retry-id "retry-1" :turn 1 :step 1
                                                      :provider "mock" :mode :normal
                                                      :policy-key "default" :retry 1
                                                      :max-retries 1 :delay-ms 0
                                                      :failure (list :code "SERVER"
                                                                     :message "retry")))
                                      (v1-event :llm/retry-started 5 121
                                                (list :retry-id "retry-1" :turn 1 :step 1
                                                      :retry 1))
                                      (v1-event :assistant/chunk 6 130
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :text-delta :index 0
                                                                   :text "hello")))
                                      (v1-event :assistant/chunk 7 140
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :stop))))
                                      (let ((event (v1-event :assistant/message 8 141
                                                             (list :turn 1 :step 1
                                                                   :message +migration-message+))))
                                        (setf (getf event :source-event-seqs) (vector 6 7))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :step/end 9 142 (list :turn 1 :step 1))
                                      (v1-event :turn/end 10 143
                                                (list :turn 1 :reason (list :kind :completed))))))
         (migrated (migrate-v1-to-v2 source))
         (assistant-events
           (coerce (loop for event across (getf migrated :events)
                         when (eq (getf event :type) :assistant/attempt)
                           collect event
                         when (eq (getf event :type) :assistant/message)
                           collect event)
                   'vector)))
    (is (same assistant-events
              (vector
               (v1-event :assistant/attempt 3 110
                         (list :turn 1 :step 1
                               :stream (vector (list :type :text-chunks :time0 110 :index 0
                                                     :dt #() :texts #("partial")))))
               (let ((event (v1-event :assistant/message 6 141
                                      (list :turn 1 :step 1
                                            :message +migration-message+
                                            :stream (vector
                                                     (list :type :text-chunks :time0 130 :index 0
                                                           :dt #() :texts #("hello"))
                                                     (list :type :chunk :time 140
                                                           :chunk (list :type :finish
                                                                        :reason (list :kind :stop))))))))
                 (setf (getf event :surface-op) :append)
                 event))))))

(test v1-to-v2-moves-and-tags-the-seeded-child-marker-after-collapsing-an-attempt
  (let* ((source (v1-artifact (v1-header :id "v1-seeded" :seeded t :parent "parent") 7
                              (vector (v1-event :turn/start 0 100 (list :turn 1))
                                      (v1-event :step/start 1 101 (list :turn 1 :step 1))
                                      (v1-event :assistant/chunk 2 110
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :text-delta :index 0
                                                                   :text "hello")))
                                      (v1-event :assistant/chunk 3 120
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :stop))))
                                      (let ((event (v1-event :assistant/message 4 121
                                                             (list :turn 1 :step 1
                                                                   :message +migration-message+))))
                                        (setf (getf event :source-event-seqs) (vector 2 3))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :step/end 5 122 (list :turn 1 :step 1))
                                      (v1-event :turn/end 6 123
                                                (list :turn 1 :reason (list :kind :completed)))
                                      (v1-event :session/end-seed 7 124 +empty-object+))))
         (migrated (migrate-v1-to-v2 source)))
    (is (eql (getf migrated :inherited-event-count) 5))
    (is (same (aref (getf migrated :events) 5)
              (list :type :session/end-seed :seq 5 :time 124 :data (list :inherited t))))))

(test v1-to-v2-inserts-the-tagged-marker-for-an-explicitly-empty-inherited-seed
  (let ((source (v1-artifact (v1-header :id "v1-empty-seed" :created-at 42 :seeded t :parent "parent")
                             0 #())))
    (is (same (migrate-v1-to-v2 source)
              (list :header (list :version 2 :id "v1-empty-seed" :created-at 42
                                  :parent-session "parent" :is-seeded t :delegation-depth 0)
                    :inherited-event-count 0
                    :events (vector (list :type :session/end-seed :seq 0 :time 42
                                          :data (list :inherited t))))))))

(test v1-to-v2-inserts-a-tagged-marker-after-a-retained-inherited-prefix
  (let* ((source (v1-artifact (v1-header :id "v1-retained-seed" :seeded t :parent "parent")
                              1
                              (vector (v1-event :feedback/record 0 9 (list :text "inherited")))))
         (migrated (migrate-v1-to-v2 source)))
    (is (eql (getf migrated :inherited-event-count) 1))
    (is (same (aref (getf migrated :events) 0) (v1-event :feedback/record 0 9 (list :text "inherited"))))
    (is (same (aref (getf migrated :events) 1)
              (list :type :session/end-seed :seq 1 :time 9 :data (list :inherited t))))))

(test v1-to-v2-refuses-a-message-whose-content-disagrees-with-its-cited-stream
  (let ((source (v1-artifact (v1-header :id "v1-disagreement") 0
                             (vector (v1-event :turn/start 0 100 (list :turn 1))
                                     (v1-event :step/start 1 101 (list :turn 1 :step 1))
                                     (chunk 2 "actual")
                                     (chunk 3 :finish)
                                     (let ((event (v1-event :assistant/message 4 121
                                                            (list :turn 1 :step 1
                                                                  :message (let ((m (copy-list +migration-message+)))
                                                                             (setf (getf m :content)
                                                                                   (vector (list :type :text
                                                                                                :text "different")))
                                                                             m)))))
                                       (setf (getf event :source-event-seqs) (vector 2 3))
                                       (setf (getf event :surface-op) :append)
                                       event)
                                     (v1-event :step/end 5 122 (list :turn 1 :step 1))
                                     (v1-event :turn/end 6 123
                                               (list :turn 1 :reason (list :kind :completed)))))))
    (is (signalled-with "message content disagrees with its embedded stream"
                        (lambda () (migrate-v1-to-v2 source))))))

(test v1-to-v2-refuses-an-undeclared-reference-into-a-consumed-chunk
  (let ((source (v1-artifact (v1-header :id "v1-consumed-reference") 0
                             (vector (v1-event :turn/start 0 100 (list :turn 1))
                                     (v1-event :step/start 1 101 (list :turn 1 :step 1))
                                     (v1-event :assistant/chunk 2 110
                                               (list :turn 1 :step 1
                                                     :chunk (list :type :text-delta :index 0
                                                                  :text "partial")))
                                     (v1-event :assistant/chunk 3 120
                                               (list :turn 1 :step 1
                                                     :chunk (list :type :finish
                                                                  :reason (list :kind :error
                                                                                :failure (list :code "UNKNOWN"
                                                                                               :message "failed")))))
                                     (v1-event :step/end 4 121 (list :turn 1 :step 1))
                                     (v1-event :turn/end 5 122
                                               (list :turn 1 :reason (list :kind :error
                                                                            :error (list :code "UNKNOWN"
                                                                                         :message "failed"))))
                                     (v1-event :command/run 6 123
                                               (list :command-id "command-1" :name "inspect"
                                                     :source (list :kind :user)))
                                     (v1-event :command/done 7 124
                                               (list :command-id "command-1" :kind :success
                                                     :source-event-seq 3))))))
    (is (signalled-with "command/done 7 sourceEventSeq targets consumed assistant/chunk 3"
                        (lambda () (migrate-v1-to-v2 source))))))

(test v1-to-v2-refuses-an-undeclared-event-even-when-its-envelope-says-ignorable
  (let ((source (v1-artifact (v1-header :id "v1-unknown") 0
                             (vector (event-with (v1-event :external/info 0 100 (list :text "unknown"))
                                                 :ignorable t)))))
    (is (signalled-with "format v1 contains unknown event type \"external/info\" at seq 0"
                        (lambda () (migrate-v1-to-v2 source))))))

(test v1-to-v2-retains-a-legacy-message-as-an-empty-embedded-stream
  (dolist (source-event-seqs (list nil #()))
    (let* ((id (format nil "v1-legacy-~a" source-event-seqs))
           (source (v1-artifact (v1-header :id id) 0
                                (vector (v1-event :turn/start 0 1 (list :turn 1))
                                        (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                        (let ((event (v1-event :assistant/message 2 3
                                                               (list :turn 1 :step 1
                                                                     :message +migration-message+))))
                                          (when source-event-seqs
                                            (setf (getf event :source-event-seqs)
                                                  (subseq source-event-seqs 0)))
                                          (setf (getf event :surface-op) :append)
                                          event)
                                        (v1-event :step/end 3 4 (list :turn 1 :step 1))
                                        (v1-event :turn/end 4 5
                                                  (list :turn 1 :reason (list :kind :completed))))))
           (migrated (migrate-v1-to-v2 source)))
      (is (same (getf (aref (getf migrated :events) 2) :data)
                (list :turn 1 :step 1 :message +migration-message+ :stream #())))
      (is (eq (getf (aref (getf migrated :events) 2) :surface-op) :append)))))

(test v1-to-v2-refuses-missing-partial-or-reordered-source-event-references
  (labels ((build (source-event-seqs)
             (v1-artifact (v1-header :id "v1-source-event-references") 0
                          (vector (v1-event :turn/start 0 1 (list :turn 1))
                                  (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                  (chunk 2 "hello")
                                  (chunk 3 :finish)
                                  (let ((event (v1-event :assistant/message 4 5
                                                         (list :turn 1 :step 1
                                                               :message +migration-message+))))
                                    (when source-event-seqs
                                      (setf (getf event :source-event-seqs)
                                            (subseq source-event-seqs 0)))
                                    (setf (getf event :surface-op) :append)
                                    event)
                                  (v1-event :step/end 5 6 (list :turn 1 :step 1))
                                  (v1-event :turn/end 6 7
                                            (list :turn 1 :reason (list :kind :completed)))))))
    (is (signalled-with "does not cite"
                        (lambda () (migrate-v1-to-v2 (build nil)))))
    (is (signalled-with "complete ordered attempt"
                        (lambda () (migrate-v1-to-v2 (build (vector 2))))))
    (is (signalled-with "complete ordered attempt"
                        (lambda () (migrate-v1-to-v2 (build (vector 3 2))))))))

(test v1-to-v2-rejects-messages-outside-an-open-step-during-final-validation
  (dolist (events
           (list
            (vector (v1-event :turn/start 0 1 (list :turn 1))
                    (v1-event :step/start 1 2 (list :turn 1 :step 1))
                    (chunk 2 "hello")
                    (chunk 3 :finish)
                    (v1-event :step/end 4 5 (list :turn 1 :step 1))
                    (assistant-event 5 1)
                    (v1-event :turn/end 6 7 (list :turn 1 :reason (list :kind :completed))))
            (vector (v1-event :turn/start 0 1 (list :turn 1))
                    (v1-event :step/start 1 2 (list :turn 1 :step 1))
                    (chunk 2 "hello")
                    (chunk 3 :finish)
                    (assistant-event 4 2 (vector 2 3))
                    (v1-event :step/end 5 6 (list :turn 1 :step 1))
                    (v1-event :turn/end 6 7 (list :turn 1 :reason (list :kind :completed))))))
    (is (signalled-with
         "does not match an open turn and step"
         (lambda ()
           (migrate-v1-to-v2 (v1-artifact (v1-header :id "v1-final-validation") 0 events)))))))

(test v1-to-v2-refuses-a-lineage-cut-between-members-of-one-interleaved-stream
  (let ((source (v1-artifact (v1-header :id "v1-split-cut" :seeded t :parent "parent") 3
                             (vector (v1-event :turn/start 0 1 (list :turn 1))
                                     (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                     (chunk 2 "hello")
                                     (v1-event :session/end-seed 3 4 +empty-object+)
                                     (chunk 4 :finish)
                                     (let ((event (v1-event :assistant/message 5 6
                                                            (list :turn 1 :step 1
                                                                  :message +migration-message+))))
                                       (setf (getf event :source-event-seqs) (vector 2 4))
                                       (setf (getf event :surface-op) :append)
                                       event)
                                     (v1-event :step/end 6 7 (list :turn 1 :step 1))
                                     (v1-event :turn/end 7 8
                                               (list :turn 1 :reason (list :kind :completed)))))))
    (is (signalled-with "cut 3 splits one Assistant attempt"
                        (lambda () (migrate-v1-to-v2 source))))))

(test v1-to-v2-refuses-a-lineage-cut-between-a-stream-and-its-committed-message
  (let ((source (v1-artifact (v1-header :id "v1-message-split-cut" :seeded t :parent "parent") 4
                             (vector (v1-event :turn/start 0 1 (list :turn 1))
                                     (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                     (chunk 2 "hello")
                                     (chunk 3 :finish)
                                     (v1-event :session/end-seed 4 5 +empty-object+)
                                     (let ((event (v1-event :assistant/message 5 6
                                                            (list :turn 1 :step 1
                                                                  :message +migration-message+))))
                                       (setf (getf event :source-event-seqs) (vector 2 3))
                                       (setf (getf event :surface-op) :append)
                                       event)
                                     (v1-event :step/end 6 7 (list :turn 1 :step 1))
                                     (v1-event :turn/end 7 8
                                               (list :turn 1 :reason (list :kind :completed)))))))
    (is (signalled-with "cut 4 splits one Assistant attempt"
                        (lambda () (migrate-v1-to-v2 source))))))

(test v1-to-v2-keeps-referenced-session-generation-metadata-frozen
  (let* ((reference (append (copy-list +migration-user-message+)
                            (list :id "reference"
                                  :source (list :kind :session-reference :form :recall
                                                :version 1
                                                :references
                                                (vector (list :session-id "source" :label "Source"
                                                              :captured-format-version 1
                                                              :captured-through-seq 7
                                                              :compacted nil :original-messages 1
                                                              :retained-messages 1
                                                              :omitted-messages 0 :omitted-bytes 0
                                                              :truncated nil :input-index 0))))))
         (source (v1-artifact (v1-header :id "v1-reference-generation") 0
                              (vector (let ((event (v1-event :user/message 0 1 reference)))
                                        (setf (getf event :surface-op) :append)
                                        event))))
         (migrated (migrate-v1-to-v2 source)))
    (is (same (getf (aref (getf migrated :events) 0) :data) reference))))

(test v1-to-v2-remaps-surface-compaction-title-and-command-references
  (let* ((source (v1-artifact (v1-header :id "v1-reference-map") 0
                              (vector (v1-event :turn/start 0 1 (list :turn 1))
                                      (let ((event (v1-event :user/message 1 2 +migration-user-message+)))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (let ((event (v1-event :user/message 2 3
                                                             (append (copy-list +migration-user-message+)
                                                                     (list :id "checkpoint"
                                                                           :source (list :kind :plugin
                                                                                         :plugin "test"))))))
                                        (setf (getf event :source-event-seqs) (vector 1))
                                        (setf (getf event :surface-op)
                                              (list :op :replace :start 1 :end 1))
                                        event)
                                      (v1-event :step/start 3 4 (list :turn 1 :step 1))
                                      (chunk 4 "hello")
                                      (chunk 5 :finish)
                                      (let ((event (v1-event :assistant/message 6 7
                                                             (list :turn 1 :step 1
                                                                   :message +migration-message+))))
                                        (setf (getf event :source-event-seqs) (vector 4 5))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :step/end 7 8 (list :turn 1 :step 1))
                                      (v1-event :compaction/prune 8 9
                                                (list :shadowed-range (list :start 2 :end 2)
                                                      :shadowed-seqs (vector 2)
                                                      :shadowed-token-count 1))
                                      (v1-event :session/title 9 10
                                                (list :title "Question" :message-seqs (vector 1)
                                                      :source (list :kind :fallback)))
                                      (v1-event :session/title-llm-request 10 11
                                                (list :title-provider "title-1"
                                                      :message-seqs (vector 1)
                                                      :route (list :provider "mock" :model "mock")
                                                      :system "title"
                                                      :messages (vector (list :id "title-request"
                                                                               :role :user
                                                                               :content (vector
                                                                                         (list :type :text
                                                                                               :text (format nil "Generate the session title from this JSON array of human messages:~%~a"
                                                                                                             (eikonal.harness.util.json:json-stringify
                                                                                                              (vector (list :seq 1 :text "question"))))))
                                                                               :source (list :kind :plugin
                                                                                             :plugin "dsh-session-title-llm")))
                                                      :max-tokens 20))
                                      (v1-event :command/run 11 12
                                                (list :command-id "without-source" :name "inspect"
                                                      :source (list :kind :user)))
                                      (v1-event :command/done 12 13
                                                (list :command-id "without-source" :kind :success))
                                      (v1-event :command/run 13 14
                                                (list :command-id "with-source" :name "inspect"
                                                      :source (list :kind :user)))
                                      (v1-event :command/done 14 15
                                                (list :command-id "with-source" :kind :success
                                                      :source-event-seq 8))
                                      (v1-event :turn/end 15 16
                                                (list :turn 1 :reason (list :kind :completed))))))
         (migrated (migrate-v1-to-v2 source))
         (events (getf migrated :events)))
    (is (same (getf (loop for event across events
                          when (eq (getf event :type) :compaction/prune) return event)
                    :data)
              (list :shadowed-range (list :start 2 :end 2)
                    :shadowed-seqs (vector 2)
                    :shadowed-token-count 1)))
    (is (same (map 'vector (lambda (event) (getf (getf event :data) :message-seqs))
                   (loop for event across events
                         when (eq (getf event :type) :session/title)
                           collect event))
              (vector (vector 1))))
    (is (same (map 'vector (lambda (event) (getf (getf event :data) :message-seqs))
                   (loop for event across events
                         when (eq (getf event :type) :session/title-llm-request)
                           collect event))
              (vector (vector 1))))
    (is (same (map 'vector (lambda (event) (getf event :data))
                   (loop for event across events
                         when (eq (getf event :type) :command/done) collect event))
              (vector (list :command-id "without-source" :kind :success)
                      (list :command-id "with-source" :kind :success :source-event-seq 6))))
    (is (same (vector (getf (aref events 2) :source-event-seqs)
                      (getf (aref events 2) :surface-op))
              (vector (vector 1) (list :op :replace :start 1 :end 1))))))

(test v1-to-v2-preserves-source-sequence-text-in-a-title-request
  (let* ((framed (format nil "Generate the session title from this JSON array of human messages:~%~a"
                         (eikonal.harness.util.json:json-stringify (vector (list :seq 6 :text "question")))))
         (source (v1-artifact (v1-header :id "v1-title-source-seq") 0
                              (vector (v1-event :turn/start 0 1 (list :turn 1))
                                      (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                      (chunk 2 "hello")
                                      (chunk 3 :finish)
                                      (let ((event (v1-event :assistant/message 4 5
                                                             (list :turn 1 :step 1
                                                                   :message +migration-message+))))
                                        (setf (getf event :source-event-seqs) (vector 2 3))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :step/end 5 6 (list :turn 1 :step 1))
                                      (let ((event (v1-event :user/message 6 7
                                                             +migration-user-message+)))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :session/title-llm-request 7 8
                                                (list :title-provider "title-1"
                                                      :message-seqs (vector 6)
                                                      :route (list :provider "mock" :model "mock")
                                                      :system "title"
                                                      :messages (vector (list :id "title-request"
                                                                               :role :user
                                                                               :content (vector
                                                                                         (list :type :text
                                                                                               :text framed))
                                                                               :source (list :kind :plugin
                                                                                             :plugin "dsh-session-title-llm")))
                                                      :max-tokens 20))
                                      (v1-event :turn/end 8 9
                                                (list :turn 1 :reason (list :kind :completed))))))
         (migrated (migrate-v1-to-v2 source))
         (events (getf migrated :events))
         (request (loop for event across events
                        when (eq (getf event :type) :session/title-llm-request) return event)))
    (is (same (getf (getf request :data) :message-seqs) (vector 4)))
    (is (same (aref (getf (aref (getf (getf request :data) :messages) 0) :content) 0)
              (list :type :text :text framed)))))

(test v1-to-v2-remaps-compaction-summaries-and-closes-prior-turn-groups
  (let* ((source (v1-artifact (v1-header :id "v1-summary-map") 0
                              (vector (v1-event :turn/start 0 1 (list :turn 1))
                                      (let ((event (v1-event :user/message 1 2
                                                             +migration-user-message+)))
                                        (setf (getf event :surface-op) :append)
                                        event)
                                      (v1-event :compaction/start 2 3
                                                (list :compaction-id "c" :turn 1))
                                      (v1-event :compaction/summary 3 4
                                                (list :compaction-id "c"
                                                      :summary (vector (list :type :text
                                                                               :text "summary"))
                                                      :shadowed-range (list :start 1 :end 1)
                                                      :shadowed-seqs (vector 1)
                                                      :shadowed-token-count 1
                                                      :provider "mock" :model "mock"))
                                      (let ((event (v1-event :user/message 4 5
                                                             (append (copy-list +migration-user-message+)
                                                                     (list :id "compact"
                                                                           :source (list :kind :plugin
                                                                                         :plugin "compact"
                                                                                         :compaction-id "c"))))))
                                        (setf (getf event :source-event-seqs) (vector 1))
                                        (setf (getf event :surface-op)
                                              (list :op :replace :start 1 :end 1))
                                        event)
                                      (v1-event :compaction/end 5 6
                                                (list :compaction-id "c" :turn 1))
                                      (v1-event :turn/end 6 7
                                                (list :turn 1 :reason (list :kind :completed)))
                                      (v1-event :turn/start 7 8 (list :turn 2))
                                      (v1-event :step/start 8 9 (list :turn 2 :step 1))
                                      (v1-event :step/end 9 10 (list :turn 2 :step 1))
                                      (v1-event :turn/end 10 11
                                                (list :turn 2 :reason (list :kind :completed))))))
         (migrated (migrate-v1-to-v2 source)))
    (is (same (getf (aref (getf migrated :events) 3) :data)
              (list :compaction-id "c" :summary (vector (list :type :text :text "summary"))
                    :shadowed-range (list :start 1 :end 1)
                    :shadowed-seqs (vector 1)
                    :shadowed-token-count 1 :provider "mock" :model "mock")))))

(test v1-to-v2-keeps-attempt-delimiters-isolated-across-consecutive-turns
  (let* ((failure (list :code "UNKNOWN" :message "failed"))
         (source (v1-artifact (v1-header :id "v1-two-turn-attempts") 0
                              (vector (v1-event :turn/start 0 1 (list :turn 1))
                                      (v1-event :step/start 1 2 (list :turn 1 :step 1))
                                      (v1-event :assistant/chunk 2 3
                                                (list :turn 1 :step 1
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :error
                                                                                 :failure failure))))
                                      (v1-event :step/end 3 4 (list :turn 1 :step 1))
                                      (v1-event :turn/end 4 5
                                                (list :turn 1 :reason (list :kind :error
                                                                             :error failure)))
                                      (v1-event :turn/start 5 6 (list :turn 2))
                                      (v1-event :step/start 6 7 (list :turn 2 :step 1))
                                      (v1-event :assistant/chunk 7 8
                                                (list :turn 2 :step 1
                                                      :chunk (list :type :finish
                                                                   :reason (list :kind :error
                                                                                 :failure failure))))
                                      (v1-event :step/end 8 9 (list :turn 2 :step 1))
                                      (v1-event :turn/end 9 10
                                                (list :turn 2 :reason (list :kind :error
                                                                             :error failure))))))
         (migrated (migrate-v1-to-v2 source)))
    (is (= (loop for event across (getf migrated :events)
                 count (eq (getf event :type) :assistant/attempt))
           2))))

