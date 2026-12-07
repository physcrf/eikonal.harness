;;;; payload.lisp --- the V2 admission, content, and preset suites
;;;;
;;;; Port of tests/admission.spec.ts, tests/content-admission.spec.ts,
;;;; tests/preset-migration.spec.ts, and tests/structural-regressions.spec.ts.
;;;;
;;;; One case the original writes cannot be expressed faithfully here.  The
;;;; V3-extension case in `admission.spec' classifies an unenumerated message
;;;; source (`custom-source'), and this port's source kinds are keywords.  The
;;;; sibling v0-to-v1 payload validator's `%MESSAGE-SOURCE-VALUE' default arm
;;;; requires a non-empty *string* kind, so a keyword kind the v0 inventory does
;;;; not enumerate is refused there before `payload.ts''s own `assertSource' can
;;;; classify it.  The case is therefore ported as "the V3 read admits it and the
;;;; V2 read refuses it" without asserting the V2 refusal's wording; the
;;;; relay-source and ignorable-future-source cases are stated in `migration.lisp'.
;;;;
;;;; The historical-generation routes in `content-admission.spec' — a v0 or v1
;;;; physical source through the catalog — need the v0-to-v1 migration and the v0
;;;; codec, which this repo does not have, so they are not ported; every case
;;;; over a v2 or v3 source is.

(in-package #:eikonal.harness.session.session-format-v2-to-v3/tests)

(in-suite v2-to-v3-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun text-block (&optional (text "input"))
  (list :type :text :text text))

(defun user-data (&key (id "user") (source (list :kind :user)) content)
  "One recorded human message payload."
  (list :id id
        :role :user
        :content (if content content (vector (text-block)))
        :source source))

(defun system-data (&key (turn 1) (step 1) (id "user") (plugin "context") content)
  "One recorded system message payload."
  (list :turn turn :step step
        :message (list :id id :role :system
                       :source (list :kind :plugin :plugin plugin)
                       :content (if content content (vector (text-block))))))

(defun model-source ()
  (list :kind :model :provider "mock" :model "mock"))

(defun assistant-data (&key (turn 1) (step 1) (stream #()) (content #()) (id "assistant") source)
  "One recorded assistant message payload."
  (list :turn turn :step step
        :stream stream
        :message (list :id id :role :assistant
                       :source (if source source (model-source))
                       :content content)))

(defun admission-header ()
  (v2-header :id "admission"))

(defun opening (&key (turn 1) (step 1))
  "The two events that open a turn and step."
  (list (event :turn/start 0 0 (list :turn turn))
        (event :step/start 1 0 (list :turn turn :step step))))

;;; ---------------------------------------------------------------------------
;;; admission.spec --- durable V3 admission failures
;;; ---------------------------------------------------------------------------

(test rejects-malformed-source-records
  (dolist (bad (list (event :step/start 0 1 'null)
                     (event :step/start 0 1 (list :turn 1))
                     (event :step/start 0 1 (list :turn 1 :step 1) :ignorable nil)
                     (event :user/message 0 1 (user-data))
                     (event :session/end-seed 0 1 (list :inherited nil))))
    (is (raised-p (lambda ()
                    (run-stage (admission-header) 0 (vector bad)))))))

(test retains-admitted-ignorable-markers
  (let* ((output (run-stage (admission-header) 0
                            (vector (event :turn/start 0 0 (list :turn 1))
                                    (event :step/start 1 0 (list :turn 1 :step 1))
                                    (event :feedback/record 2 3 (list :text "audit")
                                           :ignorable t)
                                    (event :step/end 3 4 (list :turn 1 :step 1))
                                    (event :step/start 4 5 (list :turn 1 :step 2))))))
    (is (= 1 (length (systems output))))
    (is (eq t (getf (aref (getf output :events) 3) :ignorable)))
    (is (not (raised-p (lambda () (restore output)))))))

(test rejects-non-dense-source-stage-input
  (let* ((started (start-stage (admission-header) 0))
         (collector (make-session-format-event-collector)))
    (is (raised-with "dense"
                     (lambda ()
                       (funcall (session-format-migration-stage-transform-event
                                 (getf started :stage))
                                (event :turn/start 1 0 (list :turn 1))
                                collector))))))

(test checks-native-metadata-versions
  (is (raised-with "format v3 header"
                   (lambda () (assert-released-v3-header (admission-header)))))
  (is (same (v3-header :id "admission")
            (funcall (session-format-codec-decode-header released-v3-session-format-codec)
                     (physical-v3-header :id "admission")))))

(test retains-native-source-extensions
  (let ((extension (event :user/message 0 1
                          (user-data :source (list :kind :custom-source :local-ref 77))
                          :surface-op :append)))
    (is (not (raised-p (lambda () (assert-event extension 3)))))
    (is (raised-p (lambda () (assert-event extension 2))))))

(test rejects-invalid-system-step-coordinates
  (dolist (step (list 0 -1 3/2))
    (is (raised-p (lambda ()
                    (encode-v3
                     (event :system/message 0 1 (system-data :step step)
                            :surface-op :append)))))))

(test refuses-appending-system-context
  (is (raised-with "protected first"
                   (lambda ()
                     (restore
                      (artifact (v3-header :id "admission") 0
                                (dense (append (opening)
                                               (list (event :user/message 0 0 (user-data)
                                                            :surface-op :append)
                                                     (event :system/message 0 0 (system-data)
                                                            :surface-op :append))))))))))

(test rejects-protected-head-replacements
  (is (raised-with "protected"
                   (lambda ()
                     (restore
                      (artifact (v3-header :id "admission") 0
                                (dense (append (opening)
                                               (list (event :system/message 0 0 (system-data)
                                                            :surface-op :append)
                                                     (event :user/message 0 0 (user-data)
                                                            :surface-op (list :op :replace
                                                                              :start-seq 2
                                                                              :end-seq 2)
                                                            :source-event-seqs #(2)))))))))))

(test rejects-malformed-file-metadata
  (dolist (attachment (list (list :attachment-id "" :name "file" :bytes 1)
                            (list :attachment-id 1 :name "file" :bytes 1)
                            (list :attachment-id "sha256:abc" :name nil :bytes 1)))
    (is (raised-with "file attachment"
                     (lambda ()
                       (run-stage (admission-header) 0
                                  (vector (event :turn/start 0 0 (list :turn 1))
                                          (event :step/start 1 0 (list :turn 1 :step 1))
                                          (event :user/message 2 3
                                                 (user-data :content (vector (list :type :file
                                                                                   :attachment attachment)))
                                                 :surface-op :append))))))))

;;; ---------------------------------------------------------------------------
;;; admission.spec --- feedback payload admission
;;; ---------------------------------------------------------------------------

(defparameter +feedback-item+
  '(:message-id "assistant" :rating :negative :version "opaque"
    :created-at 1 :updated-at 2 :note "reason"))

(test preserves-feedback
  (let* ((put (event :feedback/message-put 0 1
                     (list :session-id "admission" :item +feedback-item+)))
         (deleted (event :feedback/message-delete 1 2
                         (list :session-id "admission" :message-id "assistant")))
         (output (run-stage (admission-header) 0 (vector put deleted))))
    (is (same (getf put :data) (getf (aref (getf output :events) 0) :data)))
    (is (same (getf deleted :data) (getf (aref (getf output :events) 1) :data)))))

(test rejects-malformed-feedback
  (dolist (bad (list (event :feedback/message-delete 0 1 (list :session-id 1 :message-id "id"))
                     (event :feedback/message-delete 0 1 (list :session-id "session" :message-id 1))
                     (event :feedback/message-put 0 1
                            (list :session-id "session"
                                  :item (list :message-id nil :rating :negative :version "opaque"
                                              :created-at 1 :updated-at 2)))
                     (event :feedback/message-put 0 1
                            (list :session-id "session"
                                  :item (list :message-id "assistant" :rating :negative :version 0
                                              :created-at 1 :updated-at 2)))
                     (event :feedback/message-put 0 1
                            (list :session-id "session"
                                  :item (list :message-id "assistant" :rating :neutral :version "opaque"
                                              :created-at 1 :updated-at 2)))
                     (event :feedback/message-put 0 1
                            (list :session-id "session"
                                  :item (list :message-id "assistant" :rating :negative :version "opaque"
                                              :created-at 1 :updated-at 2 :note 12)))))
    (is (raised-with "feedback"
                     (lambda () (run-stage (admission-header) 0 (vector bad)))))))

;;; ---------------------------------------------------------------------------
;;; admission.spec --- tool result restoration
;;; ---------------------------------------------------------------------------

(defparameter +tool-call+ '(:type :tool-call :id "call" :name "tool" :arguments "{}"))

(defun tool-log (&key (name "tool") error)
  "The four events of a started tool lifecycle up to its result."
  (let ((result (list :turn 1 :step 1
                      :message (list :id "result" :role :user
                                     :source (list :kind :tool :call-id "call")
                                     :content (vector (list :type :tool-result
                                                            :tool-call-id "call"
                                                            :is-error t
                                                            :content (vector (text-block "result"))))))))
    (append (opening)
            (list (event :assistant/message 0 0
                         (assistant-data :content (vector +tool-call+))
                         :surface-op :append)
                  (event :tool/call 0 0 (list :turn 1 :step 1 :call-id "call"
                                              :name name :arguments "{}"))
                  (event :tool/result 0 0
                         (if error (append result (list :error error)) result)
                         :surface-op :append)))))

(test restores-started-tool-results
  (dolist (error (list nil (list :name "ToolError" :code "TOOL_ERROR")))
    (let* ((events (dense (tool-log :error error)))
           (output (run-stage (admission-header) 0 events)))
      (is (not (raised-p (lambda () (restore output))))))))

(test rejects-untagged-repair-identities
  (let* ((result (list :turn 1 :step 1
                       :message (list :id "result" :role :user
                                      :source (list :kind :tool :call-id "call")
                                      :content (vector (list :type :tool-result
                                                             :tool-call-id "call"
                                                             :is-error t
                                                             :content (vector (text-block "result")))))))
         (repair (event :tool/result 0 0
                        (append result (list :error (list :name "ToolNotStartedError"
                                                          :code "TOOL_NOT_STARTED")))
                        :surface-op :append)))
    (is (raised-with "exact TOOL_NOT_STARTED"
                     (lambda ()
                       (restore (artifact (v3-header :id "admission") 0
                                          (dense (append (opening)
                                                         (list (event :assistant/message 0 0
                                                                      (assistant-data :content (vector +tool-call+))
                                                                      :surface-op :append)
                                                               repair))))))))
    (let ((malformed (event :tool/result 0 0
                            (list :turn 1 :step 1
                                  :message (list :id "result" :role :user
                                                 :source (list :kind :tool :call-id 123)
                                                 :content (vector (list :type :tool-result
                                                                        :tool-call-id "call"
                                                                        :is-error t
                                                                        :content (vector (text-block "result")))))
                                  :error (list :name "ToolNotStartedError"
                                               :code "TOOL_NOT_STARTED"))
                            :surface-op :append)))
      (is (raised-with "advertised tool"
                       (lambda ()
                         (restore (artifact (v3-header :id "admission") 0
                                            (dense (append (opening)
                                                           (list (event :assistant/message 0 0
                                                                        (assistant-data :content (vector +tool-call+))
                                                                        :surface-op :append)
                                                                 malformed)))))))))))

;;; ---------------------------------------------------------------------------
;;; admission.spec --- coordinate remapping
;;; ---------------------------------------------------------------------------

(test rejects-dangling-mappings
  (let ((source (event :command/done 2 42 (list :source-event-seq 1))))
    (is (raised-with "earlier"
                     (lambda () (remap-event source 3 #()))))
    (is (raised-with "earlier"
                     (lambda ()
                       (remap-event (event :command/done 2 42 (list :source-event-seq 2)) 3
                                    (vector 0 1 2)))))
    (is (raised-with "array"
                     (lambda ()
                       (remap-event (event :command/done 2 42 (list :source-event-seq 1)
                                           :source-event-seqs 'null)
                                    3 (vector 0 1)))))))

(test leaves-command-completions
  (let ((output (run-stage (admission-header) 0
                           (vector (event :command/run 0 1 (list :command-id "cmd" :name "test"
                                                                 :source (list :kind :user)))
                                   (event :command/done 1 2 (list :command-id "cmd"
                                                                  :kind :error :text "failed"))))))
    (is (not (raised-p (lambda () (restore output)))))))

(test remaps-compaction-summary
  (let* ((summary (event :compaction/summary 4 5
                         (list :compaction-id "compact"
                               :summary (vector (text-block "summary"))
                               :shadowed-range (list :start 2 :end 2)
                               :shadowed-seqs #(2)
                               :shadowed-token-count 123
                               :provider "mock" :model "mock")))
         (output (run-stage (admission-header) 0
                            (vector (event :turn/start 0 0 (list :turn 1))
                                    (event :step/start 1 0 (list :turn 1 :step 1))
                                    (event :user/message 2 3 (user-data) :surface-op :append)
                                    (event :compaction/start 3 4 (list :compaction-id "compact"
                                                                       :turn 1))
                                    summary
                                    (event :compaction/end 5 6 (list :compaction-id "compact"
                                                                     :turn 1))))))
    (is (not (raised-p (lambda () (restore output)))))
    (let ((migrated (find :compaction/summary (getf output :events)
                          :key (lambda (e) (getf e :type)))))
      (is (same (list :compaction-id "compact"
                      :summary (vector (text-block "summary"))
                      :shadowed-range (list :start 3 :end 3)
                      :shadowed-seqs #(3)
                      :shadowed-token-count 123
                      :provider "mock" :model "mock")
                (getf migrated :data))))))

;;; ---------------------------------------------------------------------------
;;; preset-migration.spec
;;; ---------------------------------------------------------------------------

(defun preset-header ()
  (v2-header :id "code"))

(test migrates-exact-legacy-header-preset
  (dolist (preset (list nil "code" "ptc" "standard" "minimal" "custom-agent" "code-custom" "Code"))
    (let* ((source (if preset (v2-header :id "code" :agent-preset preset) (preset-header)))
           (target (funcall (session-format-migration-migrate-header session-format-v2-to-v3)
                            source)))
      (is (same (v3-header :id "code" :agent-preset (if (equal preset "code") "ptc" preset))
                target)))))

(test preserves-admitted-selection-metadata
  (dolist (preset (list "code" "ptc" "standard" "minimal" "custom-agent" "code-custom" "Code"))
    (let* ((source (event :agent-preset/selected 0 -7 (list :agent-preset preset)
                          :ignorable t))
           (output (run-stage (preset-header) 0 (vector source)))
           (migrated (aref (getf output :events) 0)))
      (is (same (list :agent-preset (if (equal preset "code") "ptc" preset))
                (getf migrated :data)))
      (is (equal preset (getf (getf source :data) :agent-preset))))))

(test refuses-malformed-durable-selection
  (dolist (data (list 'null #() +empty-object+ (list :agent-preset 1)))
    (is (raised-p (lambda ()
                    (run-stage (preset-header) 0
                               (vector (event :agent-preset/selected 0 1 data))))))))

(test refuses-unaudited-selection-fields
  (is (raised-with "unexpected field extension"
                   (lambda ()
                     (run-stage (preset-header) 0
                                (vector (event :agent-preset/selected 0 1
                                               (list :agent-preset "code")
                                               :extension "code"))))))
  (is (raised-with "unexpected field extension"
                   (lambda ()
                     (run-stage (preset-header) 0
                                (vector (event :agent-preset/selected 0 1
                                               (list :agent-preset "code"
                                                     :extension (list :agent-preset "code")))))))))

(test refuses-sparse-source-sequences
  (is (raised-with "dense"
                   (lambda ()
                     (run-stage (preset-header) 0
                                (vector (event :agent-preset/selected 19 1
                                               (list :agent-preset "code"))))))))

(test refuses-unclassified-preset-events
  (is (raised-with "unclassified"
                   (lambda ()
                     (run-stage (preset-header) 0
                                (vector (event :external/selected 0 1
                                               (list :agent-preset "code" :code "code")
                                               :ignorable t)))))))

;;; ---------------------------------------------------------------------------
;;; structural-regressions.spec --- generated identities
;;; ---------------------------------------------------------------------------

(defun request-event (&optional system)
  (event :request/header 0 0
         (append (list :reason :initial
                       :header (append (list :config (list :provider "mock" :model "mock"))
                                       (when system (list :system system)))))))

(test keeps-generated-identities-stable
  (let* ((source (dense (append (opening)
                                (list (request-event "alpha")
                                      (request-event "beta")
                                      (request-event "alpha")))))
         (ids (map 'list (lambda (e) (getf (getf (getf e :data) :message) :id))
                   (systems (run-stage (v2-header :id "structural-regressions") 0 source))))
         (again (map 'list (lambda (e) (getf (getf (getf e :data) :message) :id))
                     (systems (run-stage (v2-header :id "structural-regressions") 0 source))))
         (other (map 'list (lambda (e) (getf (getf (getf e :data) :message) :id))
                     (systems (run-stage (v2-header :id "another-session") 0 source)))))
    (is (= 4 (length ids)))
    (is (equal ids again))
    (is (every (lambda (id) (not (member id ids :test #'equal))) other))))

(test refuses-generated-head-ids
  (let* ((prefix (dense (append (opening)
                                (list (event :user/message 0 0 (user-data :id "human")
                                             :surface-op :append)
                                      (request-event "prompt")))))
         (generated (getf (getf (getf (aref (systems (run-stage (v2-header :id "structural-regressions")
                                                              0 prefix))
                                           0)
                                     :data)
                                :message)
                          :id)))
    (is (raised-p (lambda ()
                    (run-stage (v2-header :id "structural-regressions") 0
                               (dense (append (opening)
                                              (list (event :user/message 0 0 (user-data :id "human")
                                                           :surface-op :append)
                                                    (request-event "prompt")
                                                    (event :user/message 0 0 (user-data :id generated)
                                                           :surface-op :append))))))))))

(test audits-nested-tool-result-content
  (let* ((read-call '(:type :tool-call :id "call" :name "read" :arguments "{}"))
         (result (lambda (content)
                   (event :tool/result 0 0
                          (list :turn 1 :step 1
                                :message (list :id "result" :role :user
                                               :source (list :kind :tool :call-id "call")
                                               :content (vector (list :type :tool-result
                                                                      :tool-call-id "call"
                                                                      :content (vector content)))))
                          :surface-op :append :ignorable t)))
         (prefix (append (opening)
                         (list (request-event "prompt")
                               (event :assistant/message 0 0
                                      (assistant-data :content (vector read-call))
                                      :surface-op :append)
                               (event :tool/call 0 0 (list :turn 1 :step 1 :call-id "call"
                                                           :name "read" :arguments "{}")))))
         (ordinary (funcall result (text-block "file contents")))
         (unknown (funcall result (list :type :future-block :source-event-seq 2))))
    (is (not (raised-p (lambda ()
                         (restore (migrate (dense (append prefix (list ordinary)))
                                           (v2-header :id "structural-regressions") 0))))))
    (is (raised-with "cannot safely transform unclassified message content"
                     (lambda ()
                       (run-stage (v2-header :id "structural-regressions") 0
                                  (dense (append prefix (list unknown)))))))))


(defun eikonal.harness.session.session-format-v3-to-v4/tests::run-tests ()
  "Run the V3-to-V4 and merged V2-to-V3 suites."
  (let ((v3 (run 'eikonal.harness.session.session-format-v3-to-v4/tests::session-format-v3-to-v4-suite))
        (v2 (run 'eikonal.harness.session.session-format-v2-to-v3/tests::v2-to-v3-suite)))
    (explain! v3)
    (explain! v2)
    (unless (and (results-status v3) (results-status v2))
      (error "session format tests failed."))))
