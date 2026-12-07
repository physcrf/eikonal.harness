;;;; coverage.lisp --- run one test suite under sb-cover and write its HTML.
;;;;
;;;;   sbcl --non-interactive --load tools/coverage.lisp
;;;;   python3 tools/coverage-report.py        ; HTML -> docs/coverage.txt
;;;;
;;;; The target suite is EIKONAL.HARNESS.NATIVE.TOOLS/TESTS; it exercises the
;;;; recovery restarts, the approval refusal path and the execution pipeline.
;;;; Compilation goes to a coverage-only fasl tree so the normal build is not
;;;; instrumented afterwards.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(require :sb-cover)

(defparameter *checkout*
  (truename (merge-pathnames "../" (directory-namestring *load-truename*))))

(defparameter *report-directory*
  (merge-pathnames "_harness-fasl/coverage-report/" *checkout*))

(defun run ()
  (use-fasl-directory (merge-pathnames "_harness-fasl/coverage/" *checkout*))
  (proclaim '(optimize sb-cover:store-coverage-data))
  (handler-bind ((warning #'muffle-warning))
    (asdf:load-system "eikonal.harness.native.tools/tests" :force :all))
  (format t "~&COVERAGE loaded~%")
  ;; Call the suite directly: it is the loaded, instrumented code that must run.
  (funcall (find-symbol "RUN-TESTS" "EIKONAL.HARNESS.NATIVE.TOOLS/TESTS"))
  (ignore-errors
    (uiop:delete-directory-tree *report-directory* :validate t
                                :if-does-not-exist :ignore))
  (ensure-directories-exist *report-directory*)
  (sb-cover:report *report-directory*)
  (format t "~&COVERAGE-REPORT ~a~%" *report-directory*))

(run)
