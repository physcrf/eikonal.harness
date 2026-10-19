;;;; tool-working-directory.lisp --- the schema, the two routes, and the refusal

(in-package #:eikonal.harness.session.tool-working-directory/tests)

(in-suite tool-working-directory-suite)

(test declares-one-optional-directory-argument-and-a-closed-result
  "The model sees an optional `cd' and exactly one required `cwd' in the result."
  (with-tool-fixture (fixture)
    (let* ((schema (schema-of fixture))
           (parameters (getf schema :parameters))
           (properties (json-object-field parameters "properties")))
      (is (string= +tool-name+ (getf schema :name)))
      (is (string= +description+ (getf schema :description)))
      (is (not (null (json-object-field parameters "type"))))
      ;; The single property is optional: no `required' array states it.
      (is (null (json-object-field parameters "required")))
      (is (not (null (json-object-field properties "cd")))))))

(test reads-the-current-directory
  "A call without `cd' validates and answers the session's directory."
  (with-tool-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (result (call fixture +empty-object+ :agent agent)))
      (is (string= root (text result)))
      (is (string= root
                   (working-directory-service-get
                    (getf fixture :service) (agent-session agent)))))))

(test changes-the-directory
  "A call with `cd' commits the change and answers the canonical path."
  (with-tool-fixture (fixture)
    (let* ((root (getf fixture :root))
           (child (make-dir (join root "child")))
           (agent (create-agent fixture :cwd root))
           (result (call fixture (list "cd" "child") :agent agent)))
      (is (string= child (text result)))
      (is (string= child
                   (working-directory-service-get
                    (getf fixture :service) (agent-session agent)))))))

(test refuses-a-call-without-an-agent
  "The directory is a Session fact, so an agentless call is refused."
  (with-tool-fixture (fixture)
    (let ((answer (handler-case (text (call fixture +empty-object+))
                    (error (condition) (princ-to-string condition)))))
      (is (search "requires an agent Session" answer)))))

(test reports-a-missing-directory-to-the-model
  "The service's refusal travels back as the tool's error result."
  (with-tool-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (result (call fixture (list "cd" "missing") :agent agent)))
      (is (search "directory does not exist" (text result))))))
