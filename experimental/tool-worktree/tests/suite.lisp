;;;; suite.lisp --- the create_worktree tool

(in-package #:eikonal.harness.experimental.tool-worktree/tests)

(def-suite tool-worktree-suite :description "The create_worktree model tool.")

(in-suite tool-worktree-suite)

(defun created (&key (path "/pool/worktree-1") (branch "worktree-1")
                     (base-commit "abc123") (repository-root "/repo"))
  (list "path" path "branch" branch
        "baseCommit" base-commit "repositoryRoot" repository-root))

(defun tool (&optional (create (lambda (agent arguments signal)
                                (declare (ignore agent arguments signal))
                                (created))))
  (make-create-worktree-tool create))

(test the-tool-names-itself-and-requires-a-calling-agent
  (let ((definition (tool)))
    (is (equal "create_worktree" (json-object-field definition "name")))
    (is (equal +create-worktree-description+ (json-object-field definition "description")))
    ;; Both parameters are optional strings, compiled into the root object's properties.
    (let* ((parameters (json-object-field definition "parameters"))
           (properties (json-object-field parameters "properties")))
      (is (equal "object" (json-object-field parameters "type")))
      (is (equal "string" (json-object-field (json-object-field properties "name") "type")))
      (is (equal "string" (json-object-field (json-object-field properties "from") "type"))))))

(test the-output-schema-requires-all-four-members
  (let* ((definition (tool))
         (schema (json-object-field (json-object-field definition "output") "schema"))
         (properties (json-object-field schema "properties")))
    (is (equal "object" (json-object-field schema "type")))
    (is (null (json-object-field schema "additionalProperties")))
    ;; The compiled schema collects the required members at the root.
    (let ((required (coerce (json-object-field schema "required") 'list)))
      (dolist (name '("path" "branch" "baseCommit" "repositoryRoot"))
        (is (member name required :test #'equal))
        (is (equal "string" (json-object-field (json-object-field properties name) "type")))))))

(test executing-hands-the-request-to-the-creation-function
  (let* ((received '())
         (definition (tool (lambda (agent arguments signal)
                             (push (list agent arguments signal) received)
                             (created :path "/pool/feature"))))
         (value (funcall (json-object-field definition "execute")
                         (list "name" "feature" "from" "HEAD")
                         (list :agent :an-agent :signal :a-signal))))
    (is (equal 1 (length received)))
    (is (eq :an-agent (first (first received))))
    (is (eq :a-signal (third (first received))))
    (is (equal "/pool/feature" (json-object-field value "path")))
    (is (equal "abc123" (json-object-field value "baseCommit"))))
  ;; Without an agent the tool refuses.
  (signals error
    (funcall (json-object-field (tool) "execute")
             '() (list :agent nil))))

(test rendering-answers-one-json-text-block
  (let* ((definition (tool))
         (blocks (funcall (json-object-field (json-object-field definition "output") "render")
                          '()
                          (created))))
    (is (= 1 (length blocks)))
    (is (eq :text (getf (aref blocks 0) :type)))
    (let ((text (getf (aref blocks 0) :text)))
      (is (search "\"path\":\"/pool/worktree-1\"" text))
      (is (search "\"baseCommit\":\"abc123\"" text)))))

(test the-present-call-describes-a-generic-card
  (let ((presentation (funcall (json-object-field (tool) "present-call")
                               (list "name" "feature"))))
    (is (equal "generic" (getf presentation :card)))
    (is (equal "create_worktree" (getf presentation :title)))
    (is (equal "execute" (getf presentation :kind)))))

(test the-registration-entry-names-the-tool-and-its-definition
  (let ((entry (create-worktree-tool (lambda (agent arguments signal)
                                       (declare (ignore agent arguments signal))
                                       (created)))))
    (is (equal "create_worktree" (getf entry :name)))
    (is (equal "create_worktree" (json-object-field (getf entry :definition) "name")))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'tool-worktree-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness tool-worktree Common Lisp port~%"
            passed)
    (unless passed
      (error "The tool-worktree test suite failed."))
    passed))
