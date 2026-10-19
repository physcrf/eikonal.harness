;;;; developer.lisp --- native developer-message and deferred-tool admission

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun developer-message (&key (content (vector)) (id "d") (role :developer)
                               (source (list :kind :runtime-context)))
  (list :id id :role role :source source :content content))

(defun developer-event (&key (turn 1) (step 1) (message nil) header-seq)
  (event :developer/message
         (append (list :turn turn :step step
                       :message (or message (developer-message)))
                 (when header-seq (list :header-seq header-seq)))))

(test accepts-a-developer-message-with-tool-additions-and-a-header-reference
  (let ((row (developer-event
              :message (developer-message
                        :content (vector (list :type :tool-addition :tool-name "read")))
              :header-seq 2)))
    (is (null (assert-v4-developer-data row))))
  ;; No additions means no header reference, and both states pass.
  (is (null (assert-v4-developer-data (developer-event)))))

(test refuses-malformed-developer-events
  (dolist (row (list (developer-event :message (developer-message :role :user))
                     (developer-event :turn 0)
                     (developer-event :step 0)
                     (developer-event
                      :message (developer-message
                                :content (vector (list :type :tool-addition
                                                       :tool-name "read")))
                      ;; An addition without its header reference.
                      )
                     (developer-event :header-seq 2) ; headerSeq without additions
                     (developer-event
                      :message (developer-message
                                :content (vector (list :type :tool-addition
                                                       :tool-name ""))))))
    (is (refused-p (lambda () (assert-v4-developer-data row))))))

(test refuses-an-inline-definition-on-a-tool-addition
  (is (signalled-with "must omit inline tool definitions"
                      (lambda ()
                        (assert-v4-developer-data
                         (developer-event
                          :message (developer-message
                                    :content (vector (list :type :tool-addition
                                                           :tool-name "read"
                                                           :tool (list :name "read"))))
                          :header-seq 1))))))

(test refuses-a-developer-role-outside-a-developer-message
  (is (signalled-with "must occur together"
                      (lambda ()
                        (assert-v4-developer-data
                         (event :user/message
                                (list :id "u" :role :developer
                                      :source (list :kind :user)
                                      :content (vector))))))))

(test refuses-tool-change-blocks-in-streams-and-summaries
  (is (signalled-with "require developer role"
                      (lambda ()
                        (assert-v4-developer-data
                         (event :assistant/message
                                (list :stream
                                      (vector (list :type :chunk
                                                    :chunk (list :type :block-start
                                                                 :block-type :tool-addition)))))))))
  (is (signalled-with "requires developer role"
                      (lambda ()
                        (assert-v4-developer-data
                         (event :compaction/summary
                                (list :summary
                                      (vector (list :type :tool-removal
                                                    :tool-name "read")))))))))

(test validates-deferred-tool-schemas
  (is (null (assert-v4-developer-data
             (event :request/header
                    (list :header (list :tools
                                        (vector (list :name "read"
                                                      :defer-loading t))))))))
  (is (signalled-with "must be true"
                      (lambda ()
                        (assert-v4-developer-data
                         (event :request/header
                                (list :header (list :tools
                                                    (vector (list :name "read"
                                                                  :defer-loading nil))))))))))
