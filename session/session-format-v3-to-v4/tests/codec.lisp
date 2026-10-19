;;;; codec.lisp --- V4 framing and row admission

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun v4-physical-header ()
  (list :version 4 :id "s" :created-at 1 :is-seeded nil :delegation-depth 0))

(defun encode-header (&optional (count 0))
  (funcall (session-format-current-encoder-encode-header
            released-v4-session-format-encoder)
           (v4-physical-header) count))

(defun encode-event (event)
  (funcall (session-format-current-encoder-encode-event
            released-v4-session-format-encoder)
           event))

(defun decode-events (&rest events)
  (let* ((physical (encode-header))
         (decoder (funcall (session-format-codec-create-decoder
                            released-v4-session-format-codec)
                           physical :strict))
         (collector (make-session-format-event-collector)))
    (dolist (event events)
      (funcall (session-format-artifact-decoder-decode-row decoder)
               event collector))
    (funcall (session-format-artifact-decoder-finish decoder) collector)
    (coerce (session-format-event-collector-values collector) 'list)))

(defun v4-user-event (&key (kind :user) (surface-op :append) seq
                              (content (vector (list :type :text :text "hi"))))
  (append (list :type :user/message :time 1
                :data (list :id "u" :role :user
                            :source (list :kind kind)
                            :content content))
          (when surface-op (list :surface-op surface-op))
          (when seq (list :seq seq))))

;;; ---------------------------------------------------------------------------
;;; Headers
;;; ---------------------------------------------------------------------------

(test round-trips-a-v4-header
  (let ((physical (encode-header)))
    (is (eql 4 (getf physical :version)))
    (let ((logical (funcall (session-format-codec-decode-header
                             released-v4-session-format-codec)
                            physical)))
      (is (eql 4 (getf logical :version)))
      (is (equal "s" (getf logical :id))))))

(test refuses-a-physical-header-that-is-not-v4
  (is (signalled-with "expected format v4 physical header"
                      (lambda ()
                        (funcall (session-format-codec-decode-header
                                  released-v4-session-format-codec)
                                 (list :version 3 :id "s"))))))

;;; ---------------------------------------------------------------------------
;;; Rows
;;; ---------------------------------------------------------------------------

(test round-trips-a-native-user-message-row
  (let* ((event (v4-user-event :seq 0))
         (row (encode-event event))
         (restored (first (decode-events row))))
    (is (eq :user/message (getf restored :type)))
    (is (equal "u" (getf (getf restored :data) :id)))
    (is (eq :user (getf (getf (getf restored :data) :source) :kind)))))

(test encode-refuses-a-retained-plugin-source
  (is (signalled-with "producer-owned source kind"
                      (lambda () (encode-event (v4-user-event :kind :plugin))))))

(test encode-refuses-retired-content-and-wrappers
  ;; A V3 tool-result wrapper inside a user message is retired syntax.
  (is (signalled-with "released tool-result wrapper"
                      (lambda ()
                        (encode-event
                         (v4-user-event
                          :surface-op :append
                          :content (vector (list :type :tool-result
                                                 :tool-call-id "c"
                                                 :content (vector)))))))))

;;; ---------------------------------------------------------------------------
;;; Row admission
;;; ---------------------------------------------------------------------------

(test defers-an-ignorable-developer-row-without-reader-vocabulary
  (let ((row (list :type :developer/message :ignorable t
                   :data (list :message (list :role :developer)))))
    ;; The physical decoder has no vocabulary, so the payload is deferred.
    (is (null (assert-v4-row-admission row)))
    ;; A native reader that understands developer messages runs the check.
    (is (refused-p (lambda ()
                     (assert-v4-row-admission
                      row (let ((table (make-hash-table :test #'eq)))
                            (setf (gethash :developer/message table) t)
                            table)))))))
