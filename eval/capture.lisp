;;;; capture.lisp --- write a recording from a structural event trace.
;;;;
;;;;   sbcl --non-interactive --load eval/capture.lisp -- <task-id> <events.sexp>
;;;;
;;;; EVENTS is a list of plists, each with at least :EVENT.  The file is
;;;; validated, then written to recordings/<task-id>.sexp.  This is the capture
;;;; boundary replay.lisp consumes; it does not contact a provider.

(defparameter +dir+
  (make-pathname :name nil :type nil :defaults *load-truename*))

(defun path (name) (merge-pathnames name +dir+))

(defun usage ()
  (format *error-output* "usage: capture.lisp <task-id> <events.sexp>~%")
  (sb-ext:exit :code 2 :abort nil))

(defun valid-events-p (events)
  (and (listp events)
       (every (lambda (event)
                (and (listp event) (getf event :event)))
              events)))

(defun main ()
  (destructuring-bind (id events-file) (remove "--" (cdr sb-ext:*posix-argv*) :count 1 :test #'string=)
    (unless (and id events-file) (usage))
    (let ((events (with-open-file (s events-file)
                    (let ((*read-eval* nil)) (read s)))))
      (unless (valid-events-p events)
        (error "events file must be a list of (:event ...) plists"))
      (let ((out (path (format nil "recordings/~(~a~).sexp" id))))
        (ensure-directories-exist out)
        (with-open-file (s out :direction :output :if-exists :supersede)
          (let ((*print-pretty* t)) (prin1 events s) (terpri s)))
        (format t "~&CAPTURED ~a events=~d -> ~a~%" id (length events) out)))))

(main)
