;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.home-paths/tests)

(def-suite home-paths-suite
  :description "Resolving the harness home and joining paths onto it.")

(in-suite home-paths-suite)

(defmacro with-dsh-home ((value) &body body)
  "Run BODY with $DSH_HOME set to VALUE, restoring the previous value after.

VALUE NIL means the variable is unset, which is the state a fresh process
starts in and the one the default branch is about."
  `(let ((previous (uiop:getenv +eikonal.harness.home-env+))
         (had-previous (not (null (uiop:getenv +eikonal.harness.home-env+)))))
     (unwind-protect
          (progn
            (if ,value
                (setf (uiop:getenv +eikonal.harness.home-env+) ,value)
                (sb-posix:unsetenv +eikonal.harness.home-env+))
            ,@body)
       (if had-previous
           (setf (uiop:getenv +eikonal.harness.home-env+) previous)
           (sb-posix:unsetenv +eikonal.harness.home-env+)))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'home-paths-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness home-paths Common Lisp port~%" passed)
    (unless passed
      (error "The harness home-paths test suite failed."))
    passed))
