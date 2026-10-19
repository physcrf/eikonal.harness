;;;; suite.lisp --- the registry specialized on the subagent seam

(in-package #:eikonal.harness.preset.agent-preset-integration/tests)

(def-suite agent-preset-integration-suite
  :description "The registry answers the subagent composition seam.")

(in-suite agent-preset-integration-suite)

(cordis:defplugin integration-probe () (ctx config)
  (declare (ignore ctx config))
  nil)

(defun registry-with-preset (&key (owner (cordis:make-context)))
  "A registry over OWNER declaring one mounted `standard' preset."
  (let ((registry (make-agent-preset-registry
                   owner (make-agent-preset-policy :default "standard"))))
    (agent-preset-registry-register
     registry (list :id "standard" :plugins (vector (list :name "integration-probe")))
     :context owner)
    registry))

(test a-parent-with-no-preset-composes-nothing
  (let* ((owner (cordis:make-context))
         (registry (registry-with-preset :owner owner))
         (parent-scope (create-scope owner (list :seam-free-parent)))
         (child-scope (create-scope owner (list :seam-free-child))))
    (let ((parent-ctx (scope-ctx parent-scope))
          (child-ctx (scope-ctx child-scope)))
      (is (null (agent-presets-composed-preset registry parent-ctx)))
      (is (null (agent-presets-compose-from registry child-ctx parent-ctx)))
      (scope-dispose parent-scope)
      (scope-dispose child-scope))))

(test the-seam-composes-a-child-from-its-parent
  (let* ((owner (cordis:make-context))
         (registry (registry-with-preset :owner owner))
         (parent-scope (create-scope owner (list :seam-child-parent)))
         (child-scope (create-scope owner (list :seam-child))))
    (let ((parent-ctx (scope-ctx parent-scope))
          (child-ctx (scope-ctx child-scope)))
      ;; Bind the parent through the registry's mount path.
      (eikonal.harness.preset.agent-preset-registry:agent-preset-registry-mount registry parent-ctx)
      (is (string= "standard" (agent-presets-composed-preset registry parent-ctx)))
      (is (string= "standard" (agent-presets-compose-from registry child-ctx parent-ctx)))
      (is (string= "standard" (agent-presets-composed-preset registry child-ctx)))
      (scope-dispose parent-scope)
      (scope-dispose child-scope))))

(test the-seam-mounts-an-explicit-preset-for-a-child
  (let* ((owner (cordis:make-context))
         (registry (registry-with-preset :owner owner))
         (child-scope (create-scope owner (list :seam-explicit))))
    (let ((child-ctx (scope-ctx child-scope)))
      (is (string= "standard"
                   (eikonal.harness.subagent.subagent:agent-presets-mount
                    registry child-ctx "standard")))
      (is (string= "standard" (agent-presets-composed-preset registry child-ctx)))
      (scope-dispose child-scope))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'agent-preset-integration-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-preset integration Common Lisp port~%"
            passed)
    (unless passed
      (error "The agent-preset integration test suite failed."))
    passed))
