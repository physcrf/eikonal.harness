;;;; suite.lisp --- the declarative preset plugin

(in-package #:eikonal.harness.preset.agent-preset/tests)

(def-suite agent-preset-plugin-suite
  :description "The agent-preset plugin: schema, registration, and unload.")

(in-suite agent-preset-plugin-suite)

(defun config (&key (id "standard"))
  (list :id id :name "Standard" :description "The standard preset."
        :order 1 :plugins (vector (list :name "cordis:mount-probe"))))

(test the-row-schema-requires-an-identity-and-a-plugin-list
  (is (string= "standard" (getf (validate-config (config)) :id)))
  (signals error (validate-config (list :plugins (vector))))
  (signals error (validate-config (list :id "" :plugins (vector))))
  (signals error (validate-config (list :id "a"))))

(test loading-the-row-registers-its-definition
  (let* ((owner (cordis:make-context))
         (registry (make-agent-preset-registry
                    owner (make-agent-preset-policy :default "standard"))))
    (cordis:context-provide owner +agent-presets-service-name+ registry)
    (let ((fiber (cordis:context-plugin owner 'agent-preset-plugin (config))))
      (is (not (null fiber)))
      (let ((rows (agent-preset-registry-rows registry)))
        (is (= 1 (length rows)))
        (is (string= "standard" (getf (first rows) :id)))
        ;; The row's own mount fails here (mount-probe is not registered in this
        ;; image), and the declaration reports it instead of disappearing.
        (is (stringp (getf (first rows) :broken))))
      ;; Unloading the declaring row unregisters its definition.
      (cordis:fiber-dispose fiber)
      (is (null (agent-preset-registry-rows registry))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'agent-preset-plugin-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-preset plugin Common Lisp port~%"
            passed)
    (unless passed
      (error "The agent-preset plugin test suite failed."))
    passed))
