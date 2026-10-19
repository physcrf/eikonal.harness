;;;; system-message.lisp --- native system-message field admission

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun image-attachment (&rest overrides)
  (append overrides
          (list :attachment-id "sha256:image" :media-type "image/png"
                :bytes 1 :width 1 :height 1)))

(defun system-row (data)
  (event :system/message data))

(defun system-data (content &key (turn 1) (step 1) (id "system") (role :system)
                              (source (list :kind :system-prompt)) extra)
  (append (list :turn turn :step step
                :message (list :id id :role role :source source :content content))
          extra))

(test accepts-required-fields-and-extra-json-on-known-and-extensible-block-types
  (let ((content (vector (list :type :text :text "" :extension (list :keep t))
                         (list :type :reasoning :text "reasoning")
                         (list :type :tool-call :id "call" :name "read" :arguments "{}")
                         (list :type :file :extension t)
                         (list :type :image :attachment (image-attachment))
                         (list :type :image
                               :attachment (image-attachment
                                            :name "name"
                                            :original-dimensions (list :width 1 :height 2)
                                            :extension t)))))
    (is (null (assert-v4-system-message-fields
               (system-row (system-data content :extra t)))))))

(test rejects-malformed-fields-before-a-recoverable-scanner-can-discard-the-row
  (let ((invalid (list (system-row (system-data (vector) :turn 0))
                       (system-row (system-data (vector) :step 0))
                       (system-row (list :turn 1 :step 1 :message nil))
                       (system-row (system-data (vector) :id ""))
                       (system-row (system-data (vector) :role :user))
                       (system-row (system-data nil))
                       (system-row (system-data (vector nil)))
                       (system-row (system-data (vector (list))))
                       (system-row (system-data (vector (list :type ""))))
                       (system-row (system-data (vector (list :type :text :text 1))))
                       (system-row (system-data (vector (list :type :tool-call :id ""))))
                       (system-row (system-data (vector (list :type :tool-call
                                                              :id "id" :name ""))))
                       (system-row (system-data (vector (list :type :tool-call
                                                              :id "id" :name "name"
                                                              :arguments nil))))
                       (system-row (system-data
                                    (vector (list :type :tool-result
                                                  :tool-call-id "call"
                                                  :content (vector)))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :media-type "text/plain")))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :attachment-id "")))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :bytes -1)))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :width 0)))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :height 0)))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :name 1)))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :original-dimensions nil)))))
                       (system-row (system-data
                                    (vector (list :type :image
                                                  :attachment (image-attachment
                                                               :original-dimensions
                                                               (list :width 0 :height 1)))))))))
    (dolist (row invalid)
      (is (refused-p (lambda () (assert-v4-system-message-fields row)))
          "row ~s should be refused" row))))
