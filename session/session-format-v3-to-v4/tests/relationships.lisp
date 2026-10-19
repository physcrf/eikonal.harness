;;;; relationships.lisp --- native V4 lifecycle relationships

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defparameter +v4-header+
  (list :version 4 :id "s" :created-at 1 :is-seeded nil :delegation-depth 0))

(defun ev (type data &rest extra)
  (append (list :type type :seq 0 :time 1 :data data) extra))

(defun artifact (events &optional (cut 0))
  (list :header +v4-header+
        :inherited-event-count cut
        :events (coerce (loop for event in events
                              for index from 0
                              collect (let ((copy (copy-list event)))
                                        (setf (getf copy :seq) index)
                                        copy))
                        'vector)))

(defparameter +known-lifecycle+
  (let ((table (make-hash-table :test #'eq)))
    (dolist (type '(:turn/start :turn/end :step/start :step/end
                    :assistant/message :tool/call :tool/result
                    :developer/message :request/header :request/context
                    :tool/ptc-dispatch-start :tool/ptc-dispatch
                    :llm/retry :llm/retry-started
                    :session/title :session/title-llm-request
                    :command/run :command/done
                    :compaction/start :compaction/summary :compaction/end
                    :compaction/prune :session/end-seed
                    :user/message :system/message :assistant/attempt))
      (setf (gethash type table) t))
    table))

(defun walks (events &optional (cut 0))
  (assert-v4-lifecycle-relationships (artifact events cut) +known-lifecycle+))

(defun tool-call-block (&optional (id "c1"))
  (list :type :tool-call :id id :name "read" :arguments "{}"))

(defun tool-result-message (&optional (id "c1"))
  (list :role :tool :tool-call-id id
        :source (list :kind :tool :call-id id)
        :content (vector)))

(defun basic-turn-head ()
  (list (ev :turn/start (list :turn 1))
        (ev :step/start (list :turn 1 :step 1))))

(defun human-message (&optional (text "hello"))
  (ev :user/message
      (list :role :user
            :source (list :kind :user)
            :content (vector (list :type :text :text text)))
      :surface-op :append))

(defun signalled (fragment thunk)
  (handler-case (progn (funcall thunk) nil)
    (session-format-error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Turns, steps, and tools
;;; ---------------------------------------------------------------------------

(test walks-a-basic-turn-with-one-tool
  (let* ((assistant (ev :assistant/message
                        (list :turn 1 :step 1
                              :message (list :role :assistant
                                             :content (vector (tool-call-block))))
                        :surface-op :append))
         (call (ev :tool/call (list :turn 1 :step 1 :call-id "c1"
                                    :name "read" :arguments "{}")))
         (result (ev :tool/result
                     (list :turn 1 :step 1 :message (tool-result-message))
                     :surface-op :append))
         (events (append (basic-turn-head)
                         (list assistant call result
                               (ev :step/end (list :turn 1 :step 1))
                               (ev :turn/end (list :turn 1))))))
    (is (null (walks events)))))

(test refuses-a-tool-result-without-an-advertised-lifecycle
  (let* ((result (ev :tool/result
                     (list :turn 1 :step 1 :message (tool-result-message))
                     :surface-op :append))
         (events (append (basic-turn-head) (list result))))
    (is (signalled "has no advertised tool lifecycle"
                   (lambda () (walks events))))))

(test refuses-a-turn-ended-with-an-open-step
  (let ((events (list (ev :turn/start (list :turn 1))
                      (ev :step/start (list :turn 1 :step 1))
                      (ev :turn/end (list :turn 1)))))
    (is (signalled "does not match the open turn with no open step"
                   (lambda () (walks events))))))

(test refuses-a-step-that-skips-the-next-number
  (let ((events (list (ev :turn/start (list :turn 1))
                      (ev :step/start (list :turn 1 :step 2)))))
    (is (signalled "does not match the open turn and next step"
                   (lambda () (walks events))))))

;;; ---------------------------------------------------------------------------
;;; Compaction
;;; ---------------------------------------------------------------------------

(defun compaction-start (&optional (id "k"))
  (ev :compaction/start (list :compaction-id id :turn 1)))

(defun compaction-summary (&optional (id "k"))
  (ev :compaction/summary (list :compaction-id id
                                :shadowed-range (list :start 2 :end 2)
                                :shadowed-seqs (vector 2))))

(defun compaction-end (&optional (id "k"))
  (ev :compaction/end (list :compaction-id id :turn 1)))

(defun compaction-head ()
  (append (basic-turn-head) (list (human-message))))

(test walks-a-compaction-that-shadows-an-exact-span
  (let ((events (append (compaction-head)
                        (list (compaction-start)
                              (compaction-summary)
                              (compaction-end)
                              (ev :step/end (list :turn 1 :step 1))
                              (ev :turn/end (list :turn 1))))))
    (is (null (walks events)))))

(test refuses-a-turn-crossing-an-open-compaction
  (let ((events (append (compaction-head)
                        (list (compaction-start)
                              (ev :step/end (list :turn 1 :step 1))
                              (ev :turn/end (list :turn 1))))))
    (is (signalled "crosses an open compaction"
                   (lambda () (walks events))))))

(test refuses-a-successful-compaction-end-without-a-summary
  (let ((events (append (compaction-head)
                        (list (compaction-start)
                              (compaction-end)))))
    (is (signalled "requires one summary"
                   (lambda () (walks events))))))

;;; ---------------------------------------------------------------------------
;;; Retries
;;; ---------------------------------------------------------------------------

(defun request-header (&optional (provider "p"))
  (ev :request/header
      (list :turn 1 :step 1
            :header (list :config (list :provider provider)))))

(defun retry-event (attempt)
  (ev :llm/retry (list :turn 1 :step 1 :provider "p"
                       :retry attempt :retry-id "r" :policy-key "k")))

(test walks-a-retry-chain
  (let ((events (append (basic-turn-head)
                        (list (request-header)
                              (retry-event 1)
                              (ev :llm/retry-started
                                  (list :turn 1 :step 1 :retry-id "r" :retry 1))
                              (retry-event 2)))))
    (is (null (walks events)))))

(test refuses-a-skipped-retry-attempt
  (let ((events (append (basic-turn-head)
                        (list (request-header)
                              (retry-event 2)))))
    (is (signalled "skips its policy attempt sequence"
                   (lambda () (walks events))))))

;;; ---------------------------------------------------------------------------
;;; Titles and commands
;;; ---------------------------------------------------------------------------

(test walks-a-user-title-that-cites-nothing
  (let ((events (list (human-message)
                      (ev :session/title (list :title "hello"
                                               :source (list :kind :user)
                                               :message-seqs (vector))))))
    (is (null (walks events)))))

(test refuses-a-user-title-that-cites-messages
  (let ((events (list (human-message)
                      (ev :session/title (list :title "hello"
                                               :source (list :kind :user)
                                               :message-seqs (vector 0))))))
    (is (signalled "must be empty exactly for a user title"
                   (lambda () (walks events))))))

(test walks-a-generated-title-that-cites-a-human-message
  (let ((events (list (human-message)
                      (ev :session/title (list :title "generated"
                                               :source (list :kind :generated)
                                               :message-seqs (vector 0))))))
    (is (null (walks events)))))

(test refuses-a-title-citing-a-non-human-message
  (let ((events (list (human-message)
                      (ev :user/message (list :role :user
                                              :source (list :kind :plugin)
                                              :content (vector))
                          :surface-op :append)
                      (ev :session/title (list :title "t"
                                               :source (list :kind :generated)
                                               :message-seqs (vector 1))))))
    (is (signalled "must cite distinct earlier human user/message events"
                   (lambda () (walks events))))))

(test walks-a-command-run-and-done
  (let ((events (list (ev :command/run (list :command-id "c"))
                      (ev :command/done (list :command-id "c")))))
    (is (null (walks events)))))

(test refuses-an-unpaired-command-done
  (let ((events (list (ev :command/done (list :command-id "c")))))
    (is (signalled "has no prior command/run"
                   (lambda () (walks events))))))

;;; ---------------------------------------------------------------------------
;;; Developer additions
;;; ---------------------------------------------------------------------------

(defun header-with-read-tool ()
  (ev :request/header
      (list :turn 1 :step 1
            :header (list :config (list :provider "p")
                          :tools (vector (list :name "read"
                                               :description "Read"
                                               :parameters (list :type :object)))))))

(defun developer-addition (tool-name)
  (ev :developer/message
      (list :turn 1 :step 2
            :header-seq 2
            :message (list :role :developer
                           :source (list :kind :runtime-context)
                           :content (vector (list :type :tool-addition
                                                  :tool-name tool-name))))
      :surface-op :append))

(defun developer-head ()
  (append (basic-turn-head)
          (list (ev :request/header
                    (list :turn 1 :step 1
                          :header (list :config (list :provider "p")
                                        :tools (vector (list :name "read"
                                                             :description "Read"
                                                             :parameters
                                                             (list :type :object))))))
                (ev :step/end (list :turn 1 :step 1))
                (ev :step/start (list :turn 1 :step 2)))))

(test walks-a-developer-addition-that-names-its-header-tool
  (let ((events (append (developer-head)
                        (list (developer-addition "read")))))
    (is (null (walks events)))))

(test refuses-a-developer-addition-that-names-no-header-tool
  (let ((events (append (developer-head)
                        (list (developer-addition "missing")))))
    (is (signalled "must name exactly one tool"
                   (lambda () (walks events))))))
