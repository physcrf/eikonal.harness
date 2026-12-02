;;;; suite.lisp --- the helper runtime's dispatch

(in-package #:eikonal.harness.native.ssh-helper-runtime/tests)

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

(eikonal.harness.util.test-support:define-test-runner
    run-tests helper-runtime-suite "Harness SSH helper runtime Common Lisp port")
