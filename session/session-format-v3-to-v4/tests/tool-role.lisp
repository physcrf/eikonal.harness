;;;; tool-role.lisp --- the first-class tool-role promotion and its native admission

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun tool-call-source (&optional (call-id "c1"))
  (list :kind :tool :call-id call-id))

(defun text-content (&optional (text "ok"))
  (vector (list :type :text :text text)))

(defun wrapper (&key (call-id "c1") (content (text-content)) is-error)
  (append (list :type :tool-result
                :tool-call-id call-id
                :content content)
          (when is-error (list :is-error is-error))))

(defun v3-tool-message (&key (id "m1") (call-id "c1") (content (text-content))
                              is-error source)
  (append (list :id id :role :user
                :source (or source (tool-call-source call-id))
                :content (vector (wrapper :call-id call-id :content content
                                          :is-error is-error)))))

(defun tool-row (message)
  (event :tool/result (list :message message)))

;;; ---------------------------------------------------------------------------
;;; lift-tool-result
;;; ---------------------------------------------------------------------------

(test lifts-a-wrapper-row-into-a-first-class-tool-message
  (let* ((row (tool-row (v3-tool-message)))
         (lifted (lift-tool-result row))
         (message (getf (getf lifted :data) :message)))
    (is (not (eq row lifted)))
    (is (eq :tool (getf message :role)))
    (is (equal "c1" (getf message :tool-call-id)))
    (is (equal "m1" (getf message :id)))
    (is (same (text-content) (getf message :content)))
    (is (equal (tool-call-source) (getf message :source)))
    ;; The wrapper itself is gone from the content.
    (is (= 1 (length (getf message :content))))))

(test carries-a-stated-error-flag-and-keeps-extension-fields-namespaced
  (let* ((lifted (lift-tool-result
                  (tool-row (list :id "m1" :role :user
                                  :source (tool-call-source)
                                  :content (vector (append (wrapper :is-error t)
                                                           (list :meta 1)))
                                  :extra "kept"))))
         (result (getf (getf lifted :data) :message)))
    (is (member :is-error result))
    (is (eq t (getf result :is-error)))
    (is (equal "kept" (getf result (intern "PLUGIN:MESSAGE:EXTRA" :keyword))))
    (is (= 1 (getf result (intern "PLUGIN:RESULT:META" :keyword))))
    ;; A false flag is present, not absent.
    (let ((false-flag
            (getf (getf (lift-tool-result
                         (tool-row (list :id "m1" :role :user
                                         :source (tool-call-source)
                                         :content (vector (append (wrapper)
                                                                  (list :is-error nil))))))
                        :data)
                  :message)))
      (is (member :is-error false-flag))
      (is (null (getf false-flag :is-error))))))

(test answers-non-wrapper-rows-unchanged
  (let ((row (event :turn/start (list :turn 1))))
    (is (eq row (lift-tool-result row))))
  (let ((row (tool-row (list :id "m1" :role :assistant
                             :source (tool-call-source) :content (text-content)))))
    (is (eq row (lift-tool-result row)))))

(test refuses-malformed-wrapper-rows
  ;; A user-role row whose content is not exactly one matching wrapper.
  (dolist (message (list (list :id "m1" :role :user :source (tool-call-source)
                               :content (text-content))
                         (list :id "" :role :user :source (tool-call-source)
                               :content (vector (wrapper)))
                         (list :id "m1" :role :user
                               :source (list :kind :model)
                               :content (vector (wrapper)))))
    (is (signalled-with "requires exactly one tool-result wrapper"
                        (lambda () (lift-tool-result (tool-row message))))))
  ;; A wrapper whose call id does not match its source.
  (is (signalled-with "requires exactly one tool-result wrapper"
                      (lambda ()
                        (lift-tool-result
                         (tool-row (list :id "m1" :role :user
                                         :source (tool-call-source "c1")
                                         :content (vector (wrapper :call-id "c2"))))))))
  ;; A non-boolean error flag.
  (is (signalled-with "isError must be boolean"
                      (lambda ()
                        (lift-tool-result
                         (tool-row (list :id "m1" :role :user
                                         :source (tool-call-source)
                                         :content (vector (wrapper :is-error "yes")))))))))

(test refuses-a-nested-tool-result
  (is (signalled-with "nested tool-result"
                      (lambda ()
                        (lift-tool-result
                         (tool-row
                          (v3-tool-message
                           :content (vector (list :type :tool-result
                                                  :tool-call-id "c1"
                                                  :content (text-content))))))))))

;;; ---------------------------------------------------------------------------
;;; assert-v4-tool-result-message
;;; ---------------------------------------------------------------------------

(defun v4-tool-message (&key (call-id "c1") (role :tool) (content (text-content))
                              (id "m1") extra)
  (append (list :role role :source (tool-call-source call-id)
                :tool-call-id call-id :content content :id id)
          extra))

(test accepts-a-native-tool-message
  (let ((row (tool-row (v4-tool-message))))
    (is (null (assert-v4-tool-result-message row))))
  (let ((row (tool-row (v4-tool-message :extra (list :is-error t)))))
    (is (null (assert-v4-tool-result-message row)))))

(test refuses-malformed-native-tool-messages
  (dolist (message (list (v4-tool-message :role :user)
                         (v4-tool-message :id "")
                         (let ((message (v4-tool-message)))
                           (setf (getf message :tool-call-id) "c2")
                           message)
                         (v4-tool-message :content "nope")
                         (v4-tool-message :extra (list :is-error "yes"))))
    (is (signalled-with "format v4 tool/result"
                        (lambda ()
                          (assert-v4-tool-result-message (tool-row message))))
        "message ~s should be refused" message))
  ;; A wrapper block inside the native content.
  (is (signalled-with "released tool-result wrapper"
                      (lambda ()
                        (assert-v4-tool-result-message
                         (tool-row (v4-tool-message
                                    :content (vector (wrapper))))))))
  ;; Error metadata on the row's data demands a true flag.
  (is (signalled-with "error metadata"
                      (lambda ()
                        (assert-v4-tool-result-message
                         (event :tool/result
                                (list :message (v4-tool-message)
                                      :error (list :message "x"))))))))
