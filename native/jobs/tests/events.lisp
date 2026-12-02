;;;; events.lisp --- the registry's job event stream

(in-package #:eikonal.harness.native.jobs/tests)

(in-suite jobs-suite)

(defun event (&key (type :registered) (owner "session-1") (total nil))
  (append (list :type type :id "bash-1") (when owner (list :owner owner))
          (when total (list :total total))))

(test an-owner-subscription-hears-its-own-and-unowned-jobs
  (let* ((stream (make-job-event-stream))
         (heard '()))
    (job-events-subscribe stream (list :kind :owner :owner "session-1")
                          (lambda (item) (push (getf item :owner) heard)))
    ;; Its own job and an unowned one, but not another session's.
    (job-events-publish stream (event :owner "session-1"))
    (job-events-publish stream (event :owner nil))
    (job-events-publish stream (event :owner "session-2"))
    (is (equal (list "session-1" nil) (nreverse heard)))))

(test an-all-subscription-hears-everything
  (let* ((stream (make-job-event-stream))
         (count 0))
    (job-events-subscribe stream (list :kind :all) (lambda (item) (declare (ignore item)) (incf count)))
    (job-events-publish stream (event :owner "session-1"))
    (job-events-publish stream (event :owner "session-2"))
    (job-events-publish stream (event :owner nil))
    (is (= 3 count))))

(test a-scope-subscription-asks-the-streams-predicate
  (let* ((stream (make-job-event-stream
                  :owner-in-scope-p (lambda (owner) (equal owner "in-scope"))))
         (heard '()))
    (job-events-subscribe stream (list :kind :scope) (lambda (item) (push (getf item :owner) heard)))
    (job-events-publish stream (event :owner "in-scope"))
    (job-events-publish stream (event :owner "elsewhere"))
    (is (equal '("in-scope") (nreverse heard)))))

(test a-disposer-stops-delivery-and-a-failure-is-contained
  (let* ((stream (make-job-event-stream))
         (count 0)
         (dispose (job-events-subscribe stream (list :kind :all)
                                        (lambda (item)
                                          (declare (ignore item))
                                          (incf count)))))
    (funcall dispose)
    (job-events-publish stream (event))
    (is (= 0 count)))
  ;; A listener that throws does not stop the next one, and the failure is a
  ;; typed notification rather than a silent NIL.
  (let* ((stream (make-job-event-stream))
         (second-ran nil)
         (notified nil))
    (job-events-subscribe stream (list :kind :all) (lambda (item)
                                                     (declare (ignore item))
                                                     (error "listener failure")))
    (job-events-subscribe stream (list :kind :all) (lambda (item)
                                                     (declare (ignore item))
                                                     (setf second-ran t)))
    (handler-bind ((job-event-listener-failed
                     (lambda (condition) (setf notified condition))))
      (job-events-publish stream (event)))
    (is (not (null second-ran)))
    (is (typep notified 'job-event-listener-failed))
    (is (typep (job-event-listener-failed-cause notified) 'error))))

(test a-disposed-stream-delivers-nothing
  (let* ((stream (make-job-event-stream))
         (count 0))
    (job-events-subscribe stream (list :kind :all) (lambda (item) (declare (ignore item)) (incf count)))
    (job-events-dispose stream)
    (is (= 0 (job-events-publish stream (event))))
    (is (= 0 count))))
