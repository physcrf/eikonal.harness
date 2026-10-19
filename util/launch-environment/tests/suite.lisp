;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.launch-environment/tests)

(def-suite launch-environment-suite
  :description "Layer trust order, provenance, and the launcher's fallback.")

(in-suite launch-environment-suite)

(defun snapshot (&rest layers)
  "Build a snapshot from LAYERS, each a (source . alist) pair.

Only the file-backed layers get a path, since no file supplied the process
layer."
  (create-launch-environment-snapshot
   (loop for (source . values) in layers
         collect (if (eq source :process)
                     (list :source source :values values)
                     (list :source source :values values
                           :path (format nil "/tmp/~(~a~).env" source))))))

(defun value-of (environment name &optional sources)
  "The winning value for NAME, or NIL when no reachable layer supplies it."
  (let ((entry (if sources
                   (launch-environment-get-from environment name sources)
                   (launch-environment-get environment name))))
    (and entry (launch-environment-entry-value entry))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'launch-environment-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness launch-environment Common Lisp port~%" passed)
    (unless passed
      (error "The harness launch-environment test suite failed."))
    passed))
