;;;; retired-syntax.lisp --- retired native syntax refusals

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun request-row (data)
  (event :request/header data))

(test rejects-retired-headers-and-ptc-tags
  (dolist (row (list (request-row nil)
                     (request-row (list :header nil))
                     (request-row (list :header (list :config (list :provider "mock")
                                                      :system "")))
                     (event :tool/code-dispatch-start (list))
                     (event :tool/code-dispatch (list))))
    (is (signalled-with "format v4"
                        (lambda () (assert-v4-retired-syntax row))))))

(test keeps-known-request-fields-open-and-obsolete-ignorable-tags-opaque
  (dolist (row (list (event :turn/start (list :turn 1))
                     (request-row (list :reason "initial"
                                        :header (list :config (list :provider "mock")
                                                      :extra t)))
                     (append (event :tool/code-dispatch-start (list :unknown t))
                             (list :ignorable t))
                     (append (event :tool/code-dispatch nil)
                             (list :ignorable t))))
    (is (null (assert-v4-retired-syntax row)))))

(test rejects-wrapper-blocks-in-interpreted-content-slots
  (let ((wrapper (list :type :tool-result :tool-call-id "call" :content (vector))))
    (dolist (row (list (event :user/message (list :content (vector wrapper)))
                       (event :assistant/message (list :message (list :content (vector wrapper))))
                       (event :team/message/queued (list :message (list :content (vector wrapper))))
                       (event :agent/inbox/spliced
                              (list :inserted (vector (list :content (vector wrapper)))))
                       (event :session/title-llm-request
                              (list :messages (vector (list :content (vector wrapper)))))
                       (event :compaction/summary (list :summary (vector wrapper)))
                       (event :tool/ptc-dispatch (list :content (vector wrapper)))
                       (event :assistant/message
                              (list :stream (vector (list :type :chunk
                                                          :chunk (list :type :block-end
                                                                       :block wrapper)))))
                       (event :assistant/attempt
                              (list :stream (vector (list :type :chunk
                                                          :chunk (list :type :block-start
                                                                       :block-type :tool-result)))))))
      (is (signalled-with "released tool-result wrapper"
                          (lambda () (assert-v4-retired-syntax row)))))))

(test passes-unrelated-and-malformed-rows
  (dolist (row (list nil
                     (event :turn/start (list :turn 1))
                     (event :user/message nil)
                     (event :external/event (list :anything t))
                     (event :assistant/message (list :stream nil))))
    (is (null (assert-v4-retired-syntax row)))))
