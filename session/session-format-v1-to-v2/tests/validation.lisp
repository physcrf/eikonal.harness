;;;; validation.lisp --- the released-v2 logical validator cases
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/tests/validation.spec.ts.
;;;;
;;;; One case was skipped and is now a candidate to bring back:
;;;; "replacement misses current surface" reaches the sibling v0-to-v1 relationship
;;;; walk, whose surface replacement used to read a missing position as NIL and
;;;; signal a TYPE-ERROR; that guard is fixed — the walk now reports "... replacement
;;;; range is not on the current surface" — so the original's case can be ported
;;;; again.  See `suite.lisp'.

(in-package #:eikonal.harness.session.session-format-v1-to-v2/tests)

(in-suite v1-to-v2-suite)

(defparameter +validation-header+
  '(:version 2 :id "validation" :created-at 1 :is-seeded nil :delegation-depth 0)
  "The logical header the validation cases build their artifacts over.")

(defun logical-header-with (key value)
  "+VALIDATION-HEADER+ with KEY set to VALUE."
  (let ((copy (copy-list +validation-header+)))
    (setf (getf copy key) value)
    copy))

(defun surface-event (type seq data &key surface-op source-event-seqs)
  "One surface event carrying the envelope members asked for."
  (let ((event (validation-event type seq data)))
    (when surface-op
      (setf (getf event :surface-op) surface-op))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) source-event-seqs))
    event))

;;; ---------------------------------------------------------------------------
;;; The logical header
;;; ---------------------------------------------------------------------------

(test v2-header-accepts-minimal-and-complete-logical-headers
  (finishes (assert-released-v2-header +validation-header+))
  (finishes (assert-released-v2-header
             (list :version 2 :id "validation" :created-at 1 :cwd "/work"
                   :parent-session "parent" :is-seeded nil :origin :subagent
                   :delegation-depth 0 :agent-preset "default"))))

(test v2-header-rejects-exact-logical-header-drift
  (flet ((reject (header fragment)
           (is (signalled-with fragment (lambda () (assert-released-v2-header header))))))
    (reject nil "must be an object")
    (reject #() "must be an object")
    (reject "header" "must be an object")
    (reject (plist-remove +validation-header+ :id) "lacks required field id")
    (reject (logical-header-with :extra t) "unexpected field extra")
    (reject (logical-header-with :version 1) "expected format v2")
    (reject (logical-header-with :id 1) "id must be a string")
    (reject (logical-header-with :created-at -1) "createdAt")
    (reject (logical-header-with :delegation-depth -1) "delegationDepth")
    (reject (logical-header-with :is-seeded 1) "isSeeded must be boolean")
    (reject (logical-header-with :cwd 1) "cwd must be absolute")
    (reject (logical-header-with :cwd "relative") "cwd must be absolute")
    (reject (logical-header-with :parent-session 1) "parentSession must be a string")
    (reject (logical-header-with :agent-preset 1) "agentPreset must be a string")
    (reject (logical-header-with :origin :parent) "origin must be \"subagent\"")))

;;; ---------------------------------------------------------------------------
;;; Event envelopes and payloads
;;; ---------------------------------------------------------------------------

(test v2-artifact-accepts-empty-artifacts-and-true-ignorable-markers
  (finishes (assert-released-v2-artifact (validation-artifact #())))
  (finishes (assert-released-v2-artifact
             (validation-artifact
              (vector (validation-event :feedback/record 0 (list :text "feedback")
                                        (list :ignorable t)))))))

(test v2-artifact-preserves-the-referenced-session-generation
  (labels ((containing (captured-format-version)
             (let ((source (list :kind :session-reference :form :recall :version 1
                                 :references
                                 (vector (list :session-id "source" :label "Source"
                                               :captured-format-version captured-format-version
                                               :captured-through-seq 0 :compacted nil
                                               :original-messages 1 :retained-messages 1
                                               :omitted-messages 0 :omitted-bytes 0
                                               :truncated nil :input-index 0)))))
               (validation-artifact
                (vector (surface-event :user/message 0
                                       (list :id "reference" :role :user
                                             :content (vector +text-block+) :source source)
                                       :surface-op :append))))))
    (finishes (assert-released-v2-artifact (containing 1)))
    (finishes (assert-released-v2-artifact (containing 2)))
    (is (signalled-with "capturedFormatVersion" (lambda () (assert-released-v2-artifact (containing 0)))))
    (is (signalled-with "capturedFormatVersion" (lambda () (assert-released-v2-artifact (containing 3)))))))

(test v2-artifact-rejects-exact-event-or-payload-drift
  (flet ((reject (value fragment)
           (is (signalled-with fragment (lambda () (assert-released-v2-artifact value))))))
    (reject (validation-artifact #() +validation-header+ 1) "exceeds its events")
    (reject (validation-artifact (vector (validation-event :feedback/record 0 (list :text "x")))
                                 +validation-header+ 1)
            "unseeded")
    (reject (validation-artifact (vector nil)) "event 0 must be an object")
    (reject (validation-artifact (vector (list :type 1 :seq 0 :time 1 :data +empty-object+)))
            "type must be a string")
    (reject (validation-artifact
             (vector (validation-event :external/unknown 0 +empty-object+ (list :ignorable t))))
            "unknown event type \"external/unknown\"")
    (reject (validation-artifact (vector (list :type :feedback/record :seq 0 :time 1)))
            "lacks required field data")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x") (list :surface-op :append))))
            "unexpected field surfaceOp")
    (reject (validation-artifact
             (vector (event-with (surface-event :user/message 0 (user-data) :surface-op :append)
                                 :extra t)))
            "unexpected field extra")
    (reject (validation-artifact (vector (validation-event :feedback/record 1 (list :text "x"))))
            "not dense")
    (reject (validation-artifact (vector (event-with (feedback 0) :time 0.5)))
            "time")
    (reject (validation-artifact (vector (event-with (feedback 0) :ignorable nil)))
            "ignorable must be true")
    (reject (validation-artifact (vector (validation-event :feedback/record 0 nil)))
            "data must be an object")
    (reject (validation-artifact (vector (validation-event :feedback/record 0 +empty-object+)))
            "lacks required field text")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x" :extra t))))
            "unexpected field extra")
    (reject (validation-artifact (vector (validation-event :feedback/record 0 (list :text ""))))
            "non-empty string")))

(test v2-artifact-rejects-production-drift-before-payload-restoration
  (flet ((reject (value fragment)
           (is (signalled-with
                fragment
                (lambda () (restore-released-v2-artifact value (%v2-event-type-predicate)))))))
    (reject (validation-artifact #() +validation-header+ 1) "exceeds its events")
    (reject (validation-artifact (vector (validation-event :feedback/record 0 (list :text "x")))
                                 +validation-header+ 1)
            "unseeded")
    (reject (validation-artifact (vector (list :type 1 :seq 0 :time 1 :data +empty-object+)))
            "type must be a string")
    (reject (validation-artifact (vector (validation-event :feedback/record 1 (list :text "x"))))
            "not dense")
    (reject (validation-artifact (vector (event-with (feedback 0) :ignorable nil)))
            "ignorable must be true")))

(test v2-artifact-validates-opaque-members-before-relationship-checks
  (dotimes (index 2)
    (let ((value (validation-artifact
                  (vector (validation-event :turn/start 0 (list :turn 1))
                          (validation-event :step/start 1 (list :turn 1 :step 1))
                          (surface-event :tool/result 2 (tool-result-data (eql index 1))
                                         :surface-op :append)))))
      (is (signalled-with "no advertised tool lifecycle"
                          (lambda () (assert-released-v2-artifact value))))))
  (let* ((invalid (copy-list (tool-result-data t)))
         (meta (getf invalid :meta)))
    (setf (getf meta :callback) (list :id "callback" :fn 'undefined))
    (setf (getf invalid :meta) meta)
    (is (signalled-p
         (lambda ()
           (assert-released-v2-artifact
            (validation-artifact
             (vector (validation-event :turn/start 0 (list :turn 1))
                     (validation-event :step/start 1 (list :turn 1 :step 1))
                     (surface-event :tool/result 2 invalid :surface-op :append)))))))))

;;; ---------------------------------------------------------------------------
;;; Assistant streams
;;; ---------------------------------------------------------------------------

(test v2-artifact-accepts-successful-interrupted-legacy-empty-and-failed-streams
  (finishes (assert-released-v2-artifact
             (assistant-lifecycle :assistant/message (assistant-data))))
  (finishes (assert-released-v2-artifact
             (assistant-lifecycle :assistant/message (assistant-data :interrupted t))))
  (finishes (assert-released-v2-artifact
             (assistant-lifecycle :assistant/message
                                  (assistant-data :content #() :stream #()
                                                  :usage nil :replay-state nil))))
  (finishes (assert-released-v2-artifact
             (assistant-lifecycle :assistant/attempt
                                  (list :turn 1 :step 1
                                        :stream (vector '(:type :text-chunks :time0 3
                                                          :index 0 :dt #(1)
                                                          :texts #("a" "b"))))))))

(test v2-artifact-rejects-an-invalid-embedded-stream-or-projection
  (flet ((reject (value fragment)
           (is (signalled-with fragment (lambda () (assert-released-v2-artifact value))))))
    (reject (assistant-lifecycle :assistant/attempt (list :turn 1 :step 1 :stream nil))
            "invalid embedded stream")
    (reject (assistant-lifecycle :assistant/attempt
                                 (list :turn 1 :step 1 :stream (vector (list :type :future))))
            "invalid embedded stream")
    (reject (assistant-lifecycle :assistant/attempt
                                 (list :turn 1 :step 1
                                       :stream (vector (list :type :chunk :time 3
                                                             :chunk (list :type :future)))))
            "invalid embedded stream")
    (reject (assistant-lifecycle :assistant/attempt (list :turn -1 :step 1 :stream #()))
            "turn")
    (reject (assistant-lifecycle :assistant/attempt (list :turn 1 :step -1 :stream #()))
            "step")
    (reject (assistant-lifecycle :assistant/message
                                 (assistant-data :content (vector (list :type :text :text "different"))))
            "content disagrees")
    (reject (assistant-lifecycle :assistant/message
                                 (assistant-data :usage (list :input-tokens 9 :output-tokens 2)))
            "usage disagrees")
    (reject (assistant-lifecycle :assistant/message
                                 (assistant-data :replay-state '(:response (:id "different")
                                                                 :blocks #("text-meta"))))
            "replay state disagrees")))

;;; ---------------------------------------------------------------------------
;;; Seed and surface relationships
;;; ---------------------------------------------------------------------------

(test v2-artifact-accepts-tagged-seeded-lineage-and-an-ordinary-marker
  (let ((header (copy-list +validation-header+)))
    (setf (getf header :id) "seeded")
    (setf (getf header :is-seeded) t)
    (finishes (assert-released-v2-artifact
               (validation-artifact (vector (validation-event :session/end-seed 0 (list :inherited t)))
                                    header))))
  (finishes (assert-released-v2-artifact
             (validation-artifact (vector (validation-event :session/end-seed 0 +empty-object+))))))

(test v2-artifact-rejects-seed-lineage-disagreement
  (flet ((reject (value fragment)
           (is (signalled-with fragment (lambda () (assert-released-v2-artifact value))))))
    (reject (validation-artifact (vector (validation-event :session/end-seed 0 (list :inherited t)))
                                 (let ((header (copy-list +validation-header+)))
                                   (setf (getf header :id) "seeded")
                                   (setf (getf header :is-seeded) t)
                                   header)
                                 1)
            "seeded header disagrees")
    (reject (validation-artifact #()
                                 (let ((header (copy-list +validation-header+)))
                                   (setf (getf header :id) "seeded")
                                   (setf (getf header :is-seeded) t)
                                   header))
            "seeded header disagrees")
    (reject (validation-artifact (vector (validation-event :session/end-seed 0 (list :inherited t))))
            "unseeded")
    (reject (validation-artifact (vector (validation-event :session/end-seed 0 (list :inherited nil))))
            "inherited must be true")))

(test v2-artifact-rejects-production-seed-lineage-disagreement
  (let ((known (%v2-event-type-predicate)))
    (is (signalled-with
         "seeded header disagrees"
         (lambda ()
           (restore-released-v2-artifact
            (validation-artifact #()
                                 (let ((header (copy-list +validation-header+)))
                                   (setf (getf header :id) "seeded")
                                   (setf (getf header :is-seeded) t)
                                   header))
            known))))
    (is (signalled-with
         "unseeded"
         (lambda ()
           (restore-released-v2-artifact
            (validation-artifact (vector (validation-event :session/end-seed 0 (list :inherited t))))
            known))))))

(test v2-artifact-accepts-append-and-exact-replacement-surface-operations
  (finishes (assert-released-v2-artifact
             (validation-artifact (vector (surface-event :user/message 0 (user-data "one")
                                                         :surface-op :append)))))
  (finishes (assert-released-v2-artifact
             (validation-artifact (vector (surface-event :user/message 0 (user-data "one")
                                                         :surface-op :append)
                                          (surface-event :user/message 1 (user-data "two")
                                                         :surface-op (list :op :replace :start 0 :end 0)
                                                         :source-event-seqs (vector 0)))))))

(test v2-artifact-rejects-invalid-surface-metadata-or-relationships
  (flet ((reject (value fragment)
           (is (signalled-with fragment (lambda () (assert-released-v2-artifact value))))))
    (reject (validation-artifact
             (vector (surface-event :user/message 0 (user-data) :surface-op :append)
                     (surface-event :assistant/message 1
                                    (assistant-data :content #() :stream #()
                                                    :usage nil :replay-state nil)
                                    :surface-op :append :source-event-seqs (vector 0))))
            "obsolete chunk references")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data) :surface-op :append
                                    :source-event-seqs 0)))
            "must be an array")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data) :surface-op :append
                                    :source-event-seqs (vector -1))))
            "sourceEventSeqs member")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data) :surface-op :append
                                    :source-event-seqs (vector 1))))
            "unique earlier seqs")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (validation-event :feedback/record 1 (list :text "y"))
                     (surface-event :user/message 2 (user-data) :surface-op :append
                                    :source-event-seqs (vector 0 0))))
            "unique earlier seqs")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data) :surface-op :append
                                    :source-event-seqs #())))
            "must be non-empty")
    (reject (validation-artifact (vector (validation-event :user/message 0 (user-data))))
            "requires a surfaceOp")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data) :surface-op t)))
            "surfaceOp must be a JSON object")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start 0))))
            "lacks required member \"end\"")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start 0 :end 0 :extra t))))
            "unexpected member \"extra\"")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :append :start 0 :end 0))))
            "surfaceOp must replace")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start -1 :end 0))))
            "surface start")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start 0 :end -1))))
            "surface end")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start 1 :end 0))))
            "invalid surface replacement")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start 0 :end 1))))
            "invalid surface replacement")
    (reject (validation-artifact
             (vector (validation-event :feedback/record 0 (list :text "x"))
                     (surface-event :user/message 1 (user-data)
                                    :surface-op (list :op :replace :start 0 :end 0)
                                    :source-event-seqs (vector 0))))
            "range is not on the current surface")))

(test v2-artifact-reports-cross-event-errors-after-exact-local-validation
  (is (signalled-with
       "no matching open turn"
       (lambda ()
         (assert-released-v2-artifact
          (validation-artifact (vector (validation-event :turn/end 0
                                                         (list :turn 1
                                                               :reason (list :kind :completed)))))))))
  (is (signalled-with
       "throughSeq"
       (lambda ()
         (assert-released-v2-artifact
          (validation-artifact
           (vector (validation-event :session-log-deepseek/delivery-accepted 0
                                     (list :session-id "other" :through-seq 0
                                           :session-format-version 2)))))))))

;;; ---------------------------------------------------------------------------
;;; The restoration seam
;;; ---------------------------------------------------------------------------

(test v2-restoration-returns-the-same-artifact-and-preserves-safe-extensions
  (let ((value (validation-artifact #())))
    (is (eq (restore-released-v2-artifact value (%v2-event-type-predicate)) value)))
  (let ((ignorable-extension
          (validation-artifact
           (vector (validation-event :external/ignorable 0 (list :retained t) (list :ignorable t))))))
    (is (eq (restore-released-v2-artifact ignorable-extension (%v2-event-type-predicate))
            ignorable-extension)))
  (let ((installed-extension
          (validation-artifact (vector (validation-event :external/installed 0 (list :retained t))))))
    (is (eq (restore-released-v2-artifact
             installed-extension
             (lambda (type) (or (find type +released-v2-event-types+ :test #'eq)
                                (eq type :external/installed))))
            installed-extension)))
  (let ((extended-payload
          (validation-artifact (vector (validation-event :turn/start 0 (list :turn 1
                                                                             :post-release-member t))))))
    (is (eq (restore-released-v2-artifact extended-payload (%v2-event-type-predicate))
            extended-payload)))
  (is (signalled-with
       "unknown event type"
       (lambda ()
         (restore-released-v2-artifact
          (validation-artifact (vector (validation-event :external/unknown 0 +empty-object+)))
          (%v2-event-type-predicate))))))
