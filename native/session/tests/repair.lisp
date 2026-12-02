;;;; repair.lisp --- crash-recovery closer synthesis
;;;;
;;;; The persistence contract exercises this end to end; these tests pin the
;;;; pure function's branches, especially the synthetic error result for a tool
;;;; call the crash left unanswered — without it a resumed session replays a
;;;; dangling assistant tool call and the provider rejects the transcript.

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun turn-start (turn seq)
  (list :type :turn/start :seq seq :time seq :data (list :turn turn)))

(defun step-start (turn step seq)
  (list :type :step/start :seq seq :time seq :data (list :turn turn :step step)))

(defun assistant-call (turn step seq &rest calls)
  "An assistant message at SEQ requesting CALLS, each a (id name) pair."
  (list :type :assistant/message :seq seq :time seq
        :data (list :turn turn :step step :stream (vector)
                    :message (encode-message
                              (create-assistant-message
                               (coerce (mapcar (lambda (call)
                                                 (list :type :tool-call
                                                       :id (first call)
                                                       :name (second call)
                                                       :arguments "{}"))
                                               calls)
                                       'vector)
                               "mock" "mock")))))

(defun answered-call (turn step seq call-id)
  (list :type :tool/result :seq seq :time seq
        :data (list :turn turn :step step :message (encode-message (tool-text call-id "ok")))))

(defun closer-types (events)
  (mapcar #'event-type (interrupted-turn-closers events)))

(defun closer-seqs (events)
  (mapcar #'event-seq (interrupted-turn-closers events)))

(defun text-of-first-closer (closers)
  "The text the first synthetic tool result carries.

The V4 result is its own `:tool' message, so the text is the message's first text
block; there is no wrapping `tool-result' block to descend into."
  (let* ((message (getf (getf (first closers) :data) :message))
         (block (aref (getf message :content) 0)))
    (getf block :text)))

(test answers-nothing-for-a-balanced-log
  (is (null (interrupted-turn-closers
             (vector (turn-start 1 0)
                     (list :type :turn/end :seq 1 :time 1
                           :data (list :turn 1 :reason (list :kind :completed))))))))

(test answers-nothing-for-an-empty-log
  (is (null (interrupted-turn-closers (vector)))))

(test closes-an-open-turn-with-no-open-step
  (let* ((closers (interrupted-turn-closers (vector (turn-start 1 0)))))
    (is (equal '(:turn/end) (mapcar #'event-type closers)))
    (is (eql 1 (event-seq (first closers))))
    (is (equal (list :kind :interrupted) (getf (event-data (first closers)) :reason)))))

(test closes-an-open-step-before-the-turn
  ;; A turn/end while a step is open is an invariant violation, so the step's
  ;; boundary has to be synthesized first.
  (let ((closers (interrupted-turn-closers (vector (turn-start 1 0) (step-start 1 1 1)))))
    (is (equal '(:step/end :turn/end) (mapcar #'event-type closers)))
    (is (equal '(2 3) (mapcar #'event-seq closers)))))

(test marks-an-unrecorded-call-as-not-started
  (let* ((closers (interrupted-turn-closers
                   (vector (turn-start 2 0)
                           (step-start 2 1 1)
                           (assistant-call 2 1 2 (list "call-1" "bash")))))
         (result (first closers)))
    (is (equal '(:tool/result :step/end :turn/end) (mapcar #'event-type closers)))
    (is (equal '(3 4 5) (mapcar #'event-seq closers)))
    (is (eql 2 (getf (event-data result) :turn)))
    (is (eql 1 (getf (event-data result) :step)))
    (is (equal (list :kind :tool :call-id "call-1")
               (getf (getf (event-data result) :message) :source)))
    (is (eq t (getf (getf (event-data result) :message) :is-error)))
    (is (eq :tool (getf (getf (event-data result) :message) :role)))
    (is (equal "call-1"
               (getf (getf (event-data result) :message) :tool-call-id)))
    (is (equal +tool-not-started+ (getf (getf (event-data result) :error) :code)))
    (is (equal "The tool call was interrupted before the Harness recorded it as started. Retry it if it is still needed."
               (text-of-first-closer closers)))))

(test does-not-answer-a-call-that-already-has-a-result
  (let ((closers (interrupted-turn-closers
                  (vector (turn-start 2 0)
                          (step-start 2 1 1)
                          (assistant-call 2 1 2 (list "call-1" "bash"))
                          (answered-call 2 1 3 "call-1")))))
    (is (equal '(:step/end :turn/end) (mapcar #'event-type closers)))))

(test does-not-answer-after-the-owning-step-closed
  (let ((closers (interrupted-turn-closers
                  (vector (turn-start 2 0)
                          (step-start 2 1 1)
                          (assistant-call 2 1 2 (list "call-1" "bash"))
                          (list :type :step/end :seq 3 :time 3
                                :data (list :turn 2 :step 1))))))
    (is (equal '(:turn/end) (mapcar #'event-type closers)))
    (is (eql 4 (event-seq (first closers))))))

(test answers-only-the-still-open-turn
  ;; Turn 1 completed with its own call and result; turn 2 crashed with an
  ;; unanswered call, and only that one may get a synthetic result.
  (let* ((closers (interrupted-turn-closers
                   (vector (turn-start 1 0)
                           (step-start 1 1 1)
                           (assistant-call 1 1 2 (list "old-call" "bash"))
                           (answered-call 1 1 3 "old-call")
                           (list :type :step/end :seq 4 :time 4 :data (list :turn 1 :step 1))
                           (list :type :turn/end :seq 5 :time 5
                                 :data (list :turn 1 :reason (list :kind :completed)))
                           (turn-start 2 6)
                           (step-start 2 1 7)
                           (assistant-call 2 1 8 (list "new-call" "bash")))))
         (result (first closers)))
    (is (equal '(:tool/result :step/end :turn/end) (mapcar #'event-type closers)))
    (is (equal "new-call" (getf (getf (getf (event-data result) :message) :source) :call-id)))))

(test answers-each-unanswered-call-in-log-order
  (let* ((closers (interrupted-turn-closers
                   (vector (turn-start 1 0)
                           (step-start 1 1 1)
                           (assistant-call 1 1 2 (list "call-a" "bash") (list "call-b" "bash"))
                           (answered-call 1 1 3 "call-a"))))
         (result (first closers)))
    (is (equal '(:tool/result :step/end :turn/end) (mapcar #'event-type closers)))
    (is (equal "call-b" (getf (getf (getf (event-data result) :message) :source) :call-id)))))

(test cites-the-recorded-call-and-reports-an-unknown-outcome
  (let* ((closers (interrupted-turn-closers
                   (vector (turn-start 1 0)
                           (step-start 1 1 1)
                           (assistant-call 1 1 2 (list "call-1" "bash"))
                           (list :type :tool/call :seq 3 :time 3
                                 :data (list :turn 1 :step 1 :call-id "call-1"
                                             :name "bash" :arguments "{}")))))
         (result (first closers)))
    (is (equal '(:tool/result :step/end :turn/end) (mapcar #'event-type closers)))
    (is (eq :append (event-surface-op result)))
    (is (equalp (vector 3) (event-source-event-seqs result)))
    (is (equal (list :name "ToolOutcomeUnknownError" :code +tool-outcome-unknown+)
               (getf (event-data result) :error)))
    (let ((text (text-of-first-closer closers)))
      (is (search "retry only if the operation is read-only or idempotent" text))
      (is (search "first verify external state or ask the user" text)))))

(test ignores-a-call-with-no-matching-assistant-entry
  ;; A raw tool/call with nothing pending has nothing to answer; repair still
  ;; closes the step and the turn.
  (let ((closers (interrupted-turn-closers
                  (vector (turn-start 1 0)
                          (step-start 1 1 1)
                          (list :type :tool/call :seq 2 :time 2
                                :data (list :turn 1 :step 1 :call-id "orphan"
                                            :name "bash" :arguments "{}"))))))
    (is (equal '(:step/end :turn/end) (mapcar #'event-type closers)))))

(test reuses-the-last-event-time-and-continues-the-log
  (let ((closers (interrupted-turn-closers
                  (vector (list :type :turn/start :seq 7 :time 4242 :data (list :turn 1))))))
    (is (eql 8 (event-seq (first closers))))
    (is (eql 4242 (event-time (first closers))))))

(test close-unanswered-tool-calls-appends-an-error-result
  ;; The step cleanup runs even when the image terminates the running thread, so
  ;; it — not the tool batch — is what guarantees the boundary is answerable.
  (let* ((session (session-create "unanswered-step"))
         (call-id "call-1"))
    (session-append session :turn/start (list :turn 1))
    (session-append session :step/start (list :turn 1 :step 1))
    (session-append session :assistant/message
                    (list :turn 1 :step 1 :stream (vector)
                          :message (encode-message
                                    (create-assistant-message
                                     (vector (list :type :tool-call :id call-id
                                                   :name "bash" :arguments "{}"))
                                     "mock" "mock")))
                    :surface-op :append)
    (session-append session :tool/call
                    (list :turn 1 :step 1 :call-id call-id
                          :name "bash" :arguments "{}"))
    (is (eql 1 (close-unanswered-tool-calls session 1 1)))
    (let* ((events (session-events session 0 nil :decode t))
           (last (aref events (1- (length events))))
           (message (event-message last)))
      (is (eq :tool/result (event-type last)))
      (is (equal call-id (message-tool-call-id message)))
      (is (message-is-error message))
      (is (search "outcome is unknown"
                  (getf (aref (message-content message) 0) :text))))
    ;; A second cleanup of the same answered step has nothing left to close.
    (is (eql 0 (close-unanswered-tool-calls session 1 1)))))

(test close-unanswered-tool-calls-leaves-answered-calls-alone
  (let* ((session (session-create "answered-step"))
         (call-id "call-2"))
    (session-append session :turn/start (list :turn 1))
    (session-append session :step/start (list :turn 1 :step 1))
    (session-append session :assistant/message
                    (list :turn 1 :step 1 :stream (vector)
                          :message (encode-message
                                    (create-assistant-message
                                     (vector (list :type :tool-call :id call-id
                                                   :name "bash" :arguments "{}"))
                                     "mock" "mock")))
                    :surface-op :append)
    (session-append session :tool/call
                    (list :turn 1 :step 1 :call-id call-id
                          :name "bash" :arguments "{}"))
    (session-append session :tool/result
                    (list :turn 1 :step 1
                          :message (encode-message (tool-text call-id "ok")))
                    :surface-op :append)
    (is (eql 0 (close-unanswered-tool-calls session 1 1)))))
