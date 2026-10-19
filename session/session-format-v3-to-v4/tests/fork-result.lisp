;;;; fork-result.lisp --- native fork-generated not-started results

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun fork-data (&key (call-id "c1") (id "forked-tool-result-c1-4"))
  (list :error (list :code "TOOL_NOT_STARTED" :name "ToolNotStartedError")
        :message (list :id id :role :tool
                       :source (list :kind :tool :call-id call-id)
                       :tool-call-id call-id :is-error t
                       :content (vector (list :type :text :text "not started")))))

(test accepts-an-appended-fork-result
  (let ((row (append (list :type :tool/result :seq 4 :time 1 :surface-op :append)
                     (list :data (fork-data)))))
    (is (null (assert-v4-fork-result row))))
  ;; An absent surface marker is not the appended shape.
  (let ((row (append (list :type :tool/result :seq 4 :time 1)
                     (list :data (fork-data)))))
    (is (signalled-with "invalid V4 not-started fork result"
                        (lambda () (assert-v4-fork-result row))))))

(test accepts-a-replacement-fork-result-that-keeps-an-earlier-identity
  (let ((row (list :type :tool/result :seq 5 :time 1
                   :surface-op (list :op :replace :start-seq 4 :end-seq 4)
                   :source-event-seqs (vector 4)
                   :data (fork-data))))
    (is (null (assert-v4-fork-result row)))))

(test refuses-malformed-fork-results
  (let* ((row (lambda (&key (seq 4) (id "forked-tool-result-c1-4")
                            (surface-op :append) (source-event-seqs :absent))
                (append (list :type :tool/result :seq seq :time 1 :surface-op surface-op)
                        (unless (eq source-event-seqs :absent)
                          (list :source-event-seqs source-event-seqs))
                        (list :data (fork-data :id id))))))
    (dolist (invalid (list (funcall row :id "forked-tool-result-c1-5")
                           (funcall row :seq 5)
                           (funcall row :surface-op nil)
                           (funcall row :source-event-seqs (vector 4))))
      (is (signalled-with "invalid V4 not-started fork result"
                          (lambda () (assert-v4-fork-result invalid)))))))

(test passes-rows-that-are-not-generated-fork-results
  (is (null (assert-v4-fork-result nil)))
  (is (null (assert-v4-fork-result (event :turn/start (list :turn 1)))))
  ;; A different error code is an ordinary tool result.
  (let ((row (list :type :tool/result :seq 1 :time 1
                   :data (list :error (list :code "TOOL_OUTCOME_UNKNOWN"
                                            :name "ToolOutcomeUnknownError")))))
    (is (null (assert-v4-fork-result row)))))
