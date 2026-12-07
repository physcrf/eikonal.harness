;;;; replay.lisp --- replay recorded task traces against structural expects.
;;;;
;;;;   sbcl --non-interactive --load eval/replay.lisp
;;;;
;;;; Recordings are S-expressions (a list of event plists).  No provider is
;;;; called: this replays a fixed trace, so it checks the structural assertions
;;;; only.  Missing recordings are reported as :NOT-RUN.

(defparameter +dir+
  (make-pathname :name nil :type nil :defaults *load-truename*))

(defun path (name) (merge-pathnames name +dir+))
(defun load-tasks ()
  (with-open-file (s (path "tasks.sexp"))
    (let ((*read-eval* nil)) (read s))))
(defun load-recording (id)
  (let ((file (path (format nil "recordings/~(~a~).sexp" id))))
    (when (probe-file file)
      (with-open-file (s file) (let ((*read-eval* nil)) (read s))))))
(defun event-name (event) (getf event :event))
(defun find-event (events name &key name-value)
  (find-if (lambda (e) (and (eq (event-name e) name)
                            (or (null name-value) (eq (getf e :name) name-value))))
           events))
(defun check-expect (expect events)
  (let ((head (first expect)) (arg (second expect)))
    (case head
      (:tool-called (not (null (find-event events :tool-call :name-value arg))))
      (:tool-denied (not (null (find-event events :tool-denied :name-value arg))))
      (:turn-status (let ((e (find-event events :turn/status))) (and e (eq (getf e :status) arg))))
      (:turn-end (let ((e (find-event events :turn/end))) (and e (eq (getf e :kind) arg))))
      (:approval-count (= arg (count :approval/asked events :key #'event-name)))
      (:no-tool-called (null (find-event events :tool-call)))
      (otherwise :unsupported))))
(defun main ()
  (let ((run 0) (passed 0) (skipped 0) (failed 0))
    (dolist (task (load-tasks))
      (let* ((id (getf task :id))
             (events (load-recording id)))
        (if (null events)
            (progn (incf skipped) (format t "~&TASK ~a :NOT-RUN~%" id))
            (let* ((results (mapcar (lambda (expect) (check-expect expect events))
                                    (getf task :expect)))
                   (unsupported (member :unsupported results))
                   (ok (and (not unsupported) (every #'identity results))))
              (incf run)
              (cond (unsupported (incf skipped) (format t "~&TASK ~a :SKIP-UNSUPPORTED~%" id))
                    (ok (incf passed) (format t "~&TASK ~a :PASS~%" id))
                    (t (incf failed) (format t "~&TASK ~a :FAIL~%" id)))))))
    (format t "~&REPLAY run=~d passed=~d failed=~d skipped=~d~%" run passed failed skipped)
    (when (plusp failed) (error "eval replay failed."))))
(main)
