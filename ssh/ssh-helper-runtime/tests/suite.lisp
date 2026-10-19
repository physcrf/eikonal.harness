;;;; suite.lisp --- the helper runtime's dispatch

(in-package #:eikonal.harness.ssh.ssh-helper-runtime/tests)

(def-suite helper-runtime-suite :description "The SSH helper runtime's dispatch.")

(in-suite helper-runtime-suite)

(test the-ptc-entry-wins
  (is (equal '(:entry :ptc)
             (helper-runtime-entry (list (cons "DSH_PTC_RUNTIME_NODE" "1")
                                         (cons "DSH_SUBPROCESS_RUNNER" "podman")))))
  ;; The value must be exactly one.
  (is (equal '(:entry :runner :selection "podman")
             (helper-runtime-entry (list (cons "DSH_PTC_RUNTIME_NODE" "0")
                                         (cons "DSH_SUBPROCESS_RUNNER" "podman"))))))

(test a-selected-runner-names-itself
  (is (equal '(:entry :runner :selection "docker")
             (helper-runtime-entry (list (cons "DSH_SUBPROCESS_RUNNER" "docker")))))
  ;; An empty selection is no selection.
  (is (equal '(:entry :helper)
             (helper-runtime-entry (list (cons "DSH_SUBPROCESS_RUNNER" ""))))))

(test with-nothing-selected-the-ssh-helper-runs
  (is (equal '(:entry :helper) (helper-runtime-entry '()))))

(test the-dispatch-consumes-both-selection-variables
  (is (equal '("DSH_PTC_RUNTIME_NODE" "DSH_SUBPROCESS_RUNNER")
             (helper-runtime-consumed-variables))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'helper-runtime-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness SSH helper runtime Common Lisp port~%"
            passed)
    (unless passed
      (error "The SSH helper runtime test suite failed."))
    passed))
