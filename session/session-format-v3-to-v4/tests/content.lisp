;;;; content.lisp --- the V3 content-tag conversion

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun %slot (object key)
  (getf object key))

(defun namespaced (tag)
  (intern (string-upcase (format nil "PLUGIN:~a" tag)) :keyword))

(defun content-block (type &rest members)
  (append (list :type type) members))

(test preserves-defined-tags-and-namespaces-unknown-ones
  (let* ((known (content-block :text :text "saved" :metadata (content-block :future)))
         (unknown (content-block "vendor" :metadata (list :tag "old")))
         (content (vector known unknown))
         (converted (migrate-v3-content content "sample")))
    (is (eq known (aref converted 0)))
    (is (eq (namespaced "VENDOR") (getf (aref converted 1) :type))
        "~s" (aref converted 1))))

;;; ---------------------------------------------------------------------------

(test replaces-an-unknown-tag-with-its-namespaced-keyword
  (let ((converted (migrate-v3-content
                    (vector (content-block :future :content (vector (content-block :tool-result))))
                    "sample")))
    (is (eq (namespaced "FUTURE") (getf (aref converted 0) :type)))
    ;; Nested opaque values stay untouched.
    (is (eq :tool-result
            (getf (aref (getf (aref converted 0) :content) 0) :type)))))

(test shares-unchanged-content-and-refuses-non-arrays
  (let ((content (vector (content-block :text :text "saved")
                         (content-block :tool-call :id "c" :name "echo" :arguments "{}"))))
    (is (eq content (migrate-v3-content content "sample"))))
  (is (signalled-with "content must be an array"
                      (lambda () (migrate-v3-content nil "sample"))))
  (is (signalled-with "requires content blocks"
                      (lambda () (migrate-v3-content (vector "nope") "sample")))))

;;; ---------------------------------------------------------------------------
;;; migrate-v3-event-content
;;; ---------------------------------------------------------------------------

(defun user-event-content (content)
  (event :user/message (list :id "u" :role :user
                             :source (list :kind :user)
                             :content content)))

(test converts-declared-message-content-and-keeps-the-envelope
  (let* ((row (append (user-event-content (vector (content-block :future)))
                      (list :source-event-seqs (vector 0 2)
                            :surface-op (list :op :replace :start-seq 0 :end-seq 2))))
         (converted (migrate-v3-event-content row))
         (message (getf (getf converted :data) :data)))
    (declare (ignore message))
    (is (eq (namespaced "FUTURE")
            (getf (aref (getf (getf converted :data) :content) 0) :type)))
    (is (equal (getf row :source-event-seqs) (getf converted :source-event-seqs)))
    (is (equal (getf row :surface-op) (getf converted :surface-op)))
    ;; An event that needed nothing keeps its identity.
    (let ((plain (user-event-content (vector (content-block :text :text "x")))))
      (is (eq plain (migrate-v3-event-content plain))))))

(test converts-every-declared-content-slot
  (let ((wrapper (content-block :future)))
    (dolist (case (list (list :compaction/summary
                              (list :summary (vector wrapper)
                                    :raw-output (vector wrapper)))
                        (list :tool/ptc-dispatch (list :content (vector wrapper)))
                        (list :team/message/queued
                              (list :message (list :role :user
                                                   :content (vector wrapper))))))
      (let* ((converted (migrate-v3-event-content (event (first case) (second case))))
             (data (getf converted :data))
             (slot (case (first case)
                     (:compaction/summary (%slot data :summary))
                     (:tool/ptc-dispatch (%slot data :content))
                     (t (%slot (%slot data :message) :content)))))
        (is (eq (namespaced "FUTURE") (getf (aref slot 0) :type))
            "~a" (first case))))))

(test converts-raw-stream-block-tags-and-keeps-unchanged-streams
  (let* ((stream (vector (list :type :chunk
                               :chunk (list :type :block-start :block-type :future))
                         (list :type :chunk
                               :chunk (list :type :block-end
                                            :block (content-block :future)))))
         (row (event :assistant/message (list :message (list :role :assistant
                                                             :content (vector))
                                              :stream stream)))
         (converted (migrate-v3-event-content row))
         (converted-stream (getf (getf converted :data) :stream)))
    (is (eq (namespaced "FUTURE")
            (getf (getf (aref converted-stream 0) :chunk) :block-type)))
    (is (eq (namespaced "FUTURE")
            (getf (getf (getf (aref converted-stream 1) :chunk) :block) :type)))
    (let ((unchanged (event :assistant/message
                            (list :message (list :role :assistant :content (vector))
                                  :stream (vector (list :type :chunk
                                                        :chunk (list :type :text-delta
                                                                     :text "x")))))))
      (is (eq unchanged (migrate-v3-event-content unchanged))))))

(test refuses-a-v3-request-tool-carrying-defer-loading
  (let ((row (event :request/header
                    (list :header (list :tools (vector (list :name "echo"
                                                             :defer-loading t)))))))
    (is (signalled-with "deferLoading"
                        (lambda () (migrate-v3-event-content row)))))
  ;; A header tool without the marker passes.
  (let ((row (event :request/header
                    (list :header (list :tools (vector (list :name "echo")))))))
    (is (eq row (migrate-v3-event-content row)))))
