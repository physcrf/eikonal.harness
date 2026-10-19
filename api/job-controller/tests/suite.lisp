;;;; suite.lisp --- the roster projection

(in-package #:eikonal.harness.api.job-controller/tests)

(def-suite job-controller-suite :description "The job controller's roster projection.")

(in-suite job-controller-suite)

(defun fake-registry (&key (jobs '()))
  "A lister answering JOBS for any session."
  (lambda (session)
    (declare (ignore session))
    jobs))

(test the-observe-policy-has-its-defaults-and-bounds
  (is (equal '(:observe-flush-ms 100 :observe-max-frame-bytes 65536)
             (job-controller-config '())))
  (is (equal '(:observe-flush-ms 5 :observe-max-frame-bytes 1024)
             (job-controller-config (list :observe-flush-ms 5 :observe-max-frame-bytes 1024))))
  (dolist (config '((:observe-flush-ms 0) (:observe-flush-ms -1) (:observe-max-frame-bytes 0)))
    (let ((caught nil))
      (handler-case (job-controller-config config)
        (error () (setf caught t)))
      (is (not (null caught))))))

(test only-visible-lifecycle-events-refresh-the-roster
  ;; Own and unowned lifecycle events do.
  (dolist (type '(:registered :progress :stopping :settled :removed))
    (is (job-row-event-p (list :type type :owner "session-1") "session-1"))
    (is (job-row-event-p (list :type type :owner nil) "session-1")))
  ;; Another session's events do not.
  (is (not (job-row-event-p (list :type :registered :owner "session-2") "session-1")))
  ;; Output appends never do, even for this session: the projection already counts them.
  (is (not (job-row-event-p (list :type :output :owner "session-1") "session-1")))
  (is (not (job-row-event-p (list :type :output :owner nil) "session-1"))))

(test an-open-frame-carries-the-visible-set
  (let ((frame (job-rows-frame (fake-registry :jobs '((:id "bash-1"))) "session-1")))
    (is (eq :rows (getf frame :type)))
    (is (equal '((:id "bash-1")) (getf frame :jobs)))))

(test a-burst-coalesces-into-one-frame-after-the-open-frame
  ;; Nothing visible changed: only the open frame.
  (let ((frames (job-rows-frames (list (list :type :output :owner "session-1"))
                                 (fake-registry)
                                 "session-1")))
    (is (= 1 (length frames))))
  ;; A burst of three lifecycle commits is still one more frame.
  (let ((frames (job-rows-frames (list (list :type :registered :owner "session-1")
                                       (list :type :progress :owner "session-1")
                                       (list :type :settled :owner "session-1"))
                                 (fake-registry :jobs '((:id "bash-1")))
                                 "session-1")))
    (is (= 2 (length frames)))
    (is (equal '((:id "bash-1")) (getf (second frames) :jobs))))
  ;; Another session's burst produces no extra frame.
  (let ((frames (job-rows-frames (list (list :type :registered :owner "session-2"))
                                 (fake-registry)
                                 "session-1")))
    (is (= 1 (length frames)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'job-controller-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness job controller Common Lisp port~%"
            passed)
    (unless passed
      (error "The job controller test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; The observation frames
;;;

(defun chunk (at text bytes)
  (list :at at :bytes bytes :text text))

(test a-frame-splits-along-the-byte-budget
  ;; 30 + 30 stay under a 64-byte budget; the third chunk crosses it, closing the
  ;; first frame there, and the fourth becomes the final partial frame.
  (let ((frames (output-frames (list (chunk 0 "a" 30) (chunk 30 "b" 30)
                                     (chunk 60 "c" 10) (chunk 70 "d" 10))
                               80 nil 64)))
    (is (= 2 (length frames)))
    (is (= 3 (length (getf (first frames) :chunks))))
    ;; The frame's next is the end of its last chunk.
    (is (= 70 (getf (first frames) :next)))
    ;; The last partial frame carries the read's own next.
    (is (= 80 (getf (second frames) :next)))
    (is (= 1 (length (getf (second frames) :chunks))))))

(test one-oversized-chunk-ships-whole
  (let ((frames (output-frames (list (chunk 0 "a" 1000)) 1000 nil 64)))
    (is (= 1 (length frames)))
    (is (= 1 (length (getf (first frames) :chunks))))
    (is (= 1000 (getf (first frames) :next)))))

(test a-lossy-read-marks-only-its-first-frame
  (let ((frames (output-frames (list (chunk 0 "a" 64) (chunk 64 "b" 64)) 128 t 64)))
    (is (= 2 (length frames)))
    (is (getf (first frames) :lossy))
    (is (null (getf (second frames) :lossy))))
  ;; A lossy read with no chunks at all still reports the gap.
  (let ((frames (output-frames '() 0 t 64)))
    (is (= 1 (length frames)))
    (is (getf (first frames) :lossy))
    (is (zerop (length (getf (first frames) :chunks))))))

(test the-terminal-test-and-the-resume-offset
  (dolist (status '(:running :stopping))
    (is (not (is-terminal-status-p status))))
  (dolist (status '(:completed :failed :killed :cancelled))
    (is (is-terminal-status-p status)))
  (is (observe-offset-valid-p 0))
  (is (observe-offset-valid-p 123))
  (is (not (observe-offset-valid-p -1)))
  (is (not (observe-offset-valid-p 1.5)))
  (is (not (observe-offset-valid-p nil))))
