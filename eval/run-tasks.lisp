;;;; run-tasks.lisp --- dry-run the RH1 evaluation task list.
;;;;
;;;;   sbcl --non-interactive --load eval/run-tasks.lisp
;;;;
;;;; With no recordings this only loads and prints every task, marking it
;;;; :NOT-RUN.  It is the stable CLI/record boundary the record/replay runner
;;;; will fill in; it never claims a task passed.

(defparameter +tasks-path+
  (merge-pathnames "tasks.sexp"
                   (make-pathname :name nil :type nil
                                  :defaults *load-truename*)))

(defun load-tasks ()
  (with-open-file (stream +tasks-path+ :direction :input)
    (let ((*read-eval* nil))
      (read stream))))

(defun task-field (task key)
  (getf task key))

(defun main ()
  (let ((tasks (load-tasks))
        (seen '()))
    (dolist (task tasks)
      (let ((id (task-field task :id)))
        (when (member id seen)
          (error "duplicate task id ~s" id))
        (push id seen)
        (format t "~&TASK ~a allow=~s expect=~d status=:NOT-RUN~%"
                id
                (task-field task :allow)
                (length (task-field task :expect)))))
    (format t "~&TASKS-READY=~d RUN=0 NOT-RUN=~d~%" (length tasks) (length tasks))
    (when (/= (length tasks) 40)
      (error "expected 40 tasks, found ~d" (length tasks)))
    (values)))

(main)
