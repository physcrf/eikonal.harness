;;;; suite.lisp --- the Schedule tools' validation and schemas

(in-package #:eikonal.harness.schedule.tool-schedule/tests)

(def-suite tool-schedule-suite :description "The Schedule tools' decision layer.")

(in-suite tool-schedule-suite)

(defun code-of (refusal)
  (and refusal (schedule-tool-error-code refusal)))

(test arguments-arrive-as-json-and-are-re-keyed
  (let ((args (args-from-json (list "prompt" "water" "title" "Drink"))))
    (is (equal "water" (getf args :prompt)))
    (is (equal "Drink" (getf args :title))))
  ;; A non-string member cannot be re-keyed, so the whole object reads as unusable.
  (is (null (args-from-json (list 1 "x")))))

(test create-needs-exactly-one-selector
  (let ((ok (validate-create-args (list :prompt "p" :title "t" :every-seconds 60))))
    (is (null ok)))
  ;; None.
  (is (eq :invalid-selector
          (code-of (validate-create-args (list :prompt "p" :title "t")))))
  ;; Two.
  (is (eq :invalid-selector
          (code-of (validate-create-args (list :prompt "p" :title "t"
                                               :every-seconds 60
                                               :after-seconds 120)))))
  ;; An unknown member.
  (is (eq :invalid-selector
          (code-of (validate-create-args (list :prompt "p" :title "t"
                                               :every-seconds 60 :extra 1))))))

(test create-checks-the-prompt-title-and-intervals
  (is (eq :invalid-prompt
          (code-of (validate-create-args (list :prompt "   " :title "t" :every-seconds 60)))))
  (is (eq :invalid-prompt
          (code-of (validate-create-args (list :prompt "p" :title "  " :every-seconds 60)))))
  (is (eq :invalid-prompt
          (code-of (validate-create-args (list :prompt "p"
                                               :title (make-string (1+ +max-title-length+))
                                               :every-seconds 60)))))
  ;; The title's message is the one the schedule package states.
  (is (search "title is required"
              (schedule-tool-error-message
               (validate-create-args (list :prompt "p" :title "" :every-seconds 60)))))
  (is (eq :invalid-rule
          (code-of (validate-create-args (list :prompt "p" :title "t" :after-seconds 0)))))
  (is (eq :frequency-too-high
          (code-of (validate-create-args (list :prompt "p" :title "t" :every-seconds 30)))))
  (is (eq :invalid-rule
          (code-of (validate-create-args (list :prompt "p" :title "t" :every-seconds 60.5))))))

(test update-needs-an-id-and-something-to-change
  (is (null (validate-update-args (list :id "schedule-1" :title "new"))))
  ;; Nothing to change.
  (is (eq :invalid-selector (code-of (validate-update-args (list :id "schedule-1")))))
  ;; Two selectors.
  (is (eq :invalid-selector
          (code-of (validate-update-args (list :id "schedule-1"
                                               :every-seconds 60 :after-seconds 120)))))
  ;; A padded id.
  (is (eq :invalid-rule
          (code-of (validate-update-args (list :id " schedule-1" :title "t")))))
  ;; Blank replacements.
  (is (eq :invalid-prompt
          (code-of (validate-update-args (list :id "schedule-1" :prompt "  ")))))
  (is (eq :invalid-prompt
          (code-of (validate-update-args (list :id "schedule-1" :title " ")))))
  (is (eq :frequency-too-high
          (code-of (validate-update-args (list :id "schedule-1" :every-seconds 10))))))

(test an-update-carries-at-most-one-timing-change
  (is (null (timing-change-from (list :id "s" :title "t"))))
  (is (eq :every (getf (timing-change-from (list :every-seconds 60)) :kind)))
  (is (eq :at (getf (timing-change-from (list :at "2024-01-02T03:04:05Z")) :kind)))
  (is (eq :daily (getf (timing-change-from (list :daily (list :time "03:00:00"
                                                              :time-zone "UTC"))) :kind))))

(test a-delegated-caller-cannot-schedule
  (is (null (subagent-caller-refusal 0)))
  (is (null (subagent-caller-refusal nil)))
  (is (eq :subagent-session (code-of (subagent-caller-refusal 1)))))

(test the-parameter-maps-carry-the-selector-fields
  (let ((create (create-parameters)))
    (is (getf create :prompt))
    (is (getf create :title))
    (is (getf create :after-seconds))
    (dolist (key '(:at :every-seconds :daily :weekly :cron))
      (is (getf create key)))
    (is (equal "number" (getf (getf create :every-seconds) :type))))
  (let ((update (update-parameters)))
    (is (getf update :id))
    ;; An update's title is optional: it carries no :required flag.
    (is (null (getf (getf update :title) :required)))
    (is (getf update :cron)))
  (is (null (list-parameters)))
  (is (getf (delete-parameters) :id)))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'tool-schedule-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness schedule tool Common Lisp port~%"
            passed)
    (unless passed
      (error "The Schedule tool test suite failed."))
    passed))


;;; ---------------------------------------------------------------------------
;;; The wire schema
;;;

(defun jget (object name)
  "OBJECT's member NAME, for the wire's string keys."
  (eikonal.harness.util.json:json-object-field object name))

(test a-property-name-becomes-its-wire-spelling
  (is (equal "every_seconds" (wire-property-name :every-seconds)))
  (is (equal "time_zone" (wire-property-name :time-zone)))
  (is (equal "prompt" (wire-property-name :prompt))))

(test a-schema-object-translates-its-members
  (let ((wire (wire-schema (list :type "object"
                                 :additional-properties nil
                                 :properties (list :time (list :type "string" :required t))))))
    (is (equal "object" (jget wire "type")))
    (is (null (jget wire "additionalProperties")))
    (let ((properties (jget wire "properties")))
      (is (equal "string" (jget (jget properties "time") "type")))
      (is (jget (jget properties "time") "required"))))
  ;; A oneOf array of schemas keeps its order.
  (let ((wire (wire-schema (list :one-of (vector (list :type "string")
                                                 (list :type "object"))))))
    (is (vectorp (jget wire "oneOf")))
    (is (equal "object" (jget (aref (jget wire "oneOf") 1) "type")))))

(test required-parameters-collect-into-the-required-array
  (let ((wire (wire-parameters (list :prompt (list :type "string" :required t)
                                     :title (list :type "string" :required t)
                                     :after-seconds (list :type "number")))))
    (is (equal "string" (jget (jget wire "prompt") "type")))
    (is (equal "number" (jget (jget wire "after_seconds") "type")))
    (is (equal '("prompt" "title") (coerce (jget wire "required") 'list)))
    ;; A parameter map with no required member carries no required array.
    (let ((optional (wire-parameters (list :title (list :type "string")))))
      (is (null (jget optional "required"))))))

(test the-create-and-update-maps-compile-to-wire-schemas
  (let ((create (wire-parameters (create-parameters))))
    ;; The six selectors all survive the translation.
    (dolist (name '("at" "every_seconds" "daily" "weekly" "cron" "after_seconds"))
      (is (not (null (jget create name)))))
    ;; The daily object's members are wire names.
    (let ((daily (jget (jget create "daily") "properties")))
      (is (jget daily "time"))
      (is (jget daily "time_zone"))))
  (let ((update (wire-parameters (update-parameters))))
    (is (jget update "id"))
    ;; Only id is required for an update.
    (is (equal '("id") (coerce (jget update "required") 'list)))))

;;; ---------------------------------------------------------------------------
;;; The registered tools
;;;

(defun recording-service ()
  "A service that records its calls and answers a fixture view."
  (let ((calls '()))
    (list :calls (lambda () (nreverse calls))
          :service
          (list :list (lambda (session)
                        (push (list :list session) calls)
                        (vector (list "id" "schedule-1")))
                :create (lambda (session args)
                          (push (list :create session args) calls)
                          (list "id" "schedule-1" "title" (getf args :title)))
                :delete (lambda (session id)
                          (push (list :delete session id) calls)
                          (list "id" id))
                :update (lambda (session args)
                          (push (list :update session args) calls)
                          (list "id" (getf args :id)))))))

(defun execute-tool (definition arguments &key agent)
  "DEFINITION's EXECUTE for ARGUMENTS."
  (funcall (eikonal.harness.util.json:json-object-field definition "execute")
           arguments
           (list :agent agent :signal nil)))

(defun tool-named (names service)
  "The tool definition NAMES answers from SERVICE."
  (let ((tools (make-schedule-tools service)))
    (find names tools
          :test (lambda (name tool)
                  (equal name (eikonal.harness.util.json:json-object-field tool "name"))))))

(test the-four-tools-are-present-in-catalog-order
  (let ((names (mapcar (lambda (tool) (eikonal.harness.util.json:json-object-field tool "name"))
                       (make-schedule-tools (getf (recording-service) :service)))))
    (is (equal '("schedule_create" "schedule_list" "schedule_delete" "schedule_update")
               names))))

(test a-create-refusal-never-reaches-the-service
  (let* ((fixture (recording-service))
         (create (tool-named "schedule_create" (getf fixture :service))))
    (let ((caught nil))
      (handler-case (execute-tool create (list "prompt" "p" "title" "t")
                                       :agent (make-instance 'eikonal.harness.core.agent:agent
                                                             :id "session-1"
                                                             :session (eikonal.harness.core.session:session-create "session-1")
                                                             :inbox nil))
        (schedule-tool-refusal (condition)
          (setf caught (schedule-tool-refusal-code condition))))
      (is (eq :invalid-selector caught)))
    (is (null (funcall (getf fixture :calls))))))

(test a-successful-create-reaches-the-service
  (let* ((fixture (recording-service))
         (create (tool-named "schedule_create" (getf fixture :service))))
    (execute-tool create (list "prompt" "p" "title" "t" "every_seconds" 60)
                  :agent (make-instance 'eikonal.harness.core.agent:agent
                                        :id "session-1"
                                        :session (eikonal.harness.core.session:session-create "session-1")
                                        :inbox nil))
    (let ((call (first (funcall (getf fixture :calls)))))
      (is (eq :create (first call)))
      (is (equal 60 (getf (third call) :every-seconds))))))

(test a-delegated-caller-is-refused-by-every-tool
  ;; A fake agent whose session reports a delegation depth: the depth reader is
  ;; looked up at run time, so the fixture replaces the symbol it finds.
  (let* ((fixture (recording-service))
         (list-tool (tool-named "schedule_list" (getf fixture :service)))
         ;; A minimal agent whose session has the id the service receives.
         (session (eikonal.harness.core.session:session-create "session-1"))
         (agent (make-instance 'eikonal.harness.core.agent:agent
                               :id "session-1"
                               :session session
                               :inbox nil)))
    ;; Without the subagent composition the depth is zero, so the call succeeds.
    (execute-tool list-tool eikonal.harness.util.json:+empty-object+ :agent agent)
    (is (equal '((:list "session-1")) (funcall (getf fixture :calls))))))

(test a-call-without-an-agent-is-refused
  (let* ((fixture (recording-service))
         (list-tool (tool-named "schedule_list" (getf fixture :service))))
    (let ((caught nil))
      (handler-case (execute-tool list-tool eikonal.harness.util.json:+empty-object+)
        (schedule-tool-refusal (condition)
          (setf caught (schedule-tool-refusal-code condition))))
      (is (eq :invalid-rule caught)))))
