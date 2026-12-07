;;;; build-test-core.lisp --- load every /tests system, then save one test core.
;;;;
;;;;   sbcl --non-interactive --load tools/build-test-core.lisp
;;;;   tools/build-test-core.sh
;;;;
;;;; RH2.5: a core is the isolation boundary.  Each suite still runs in its own
;;;; process; the core only removes the ASDF load cost from every run.  Loading
;;;; all suites here does not reintroduce shared run state: no suite runs during
;;;; the build.
(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" *load-truename*))

(defun %test-systems ()
  (let ((systems '()))
    (dolist (asd (directory (merge-pathnames "**/*.asd" *default-pathname-defaults*)))
      (let ((text (uiop:read-file-string asd)))
        (ignore-errors
          (with-input-from-string (in text)
            (loop for form = (read in nil nil)
                  while form
                  when (and (consp form) (eq (first form) 'defsystem))
                    do (let ((name (second form)))
                         (when (and (stringp name)
                                    (or (uiop:string-suffix-p name "/tests")
                                        (uiop:string-suffix-p name ".tests")))
                           (pushnew name systems :test #'string=))))))))
    (sort systems #'string<)))

(let* ((systems (%test-systems))
       (core (merge-pathnames "_harness-fasl/test.core"
                              (uiop:getcwd))))
  (format t "~&TEST-CORE systems=~d core=~a~%" (length systems) core)
  (handler-bind ((warning #'muffle-warning))
    (dolist (system systems)
      (format t "~&TEST-CORE load ~a~%" system)
      (asdf:load-system system)))
  (ensure-directories-exist core)
  (format t "~&TEST-CORE saving~%")
  (finish-output)
  (sb-ext:save-lisp-and-die (namestring core)))
