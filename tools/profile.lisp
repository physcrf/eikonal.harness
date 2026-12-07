;;;; profile.lisp --- sample a few deterministic scenarios and publish the top.
;;;;
;;;;   sbcl --non-interactive --load tools/profile.lisp
;;;;
;;;; RH2.3's profile evidence: sb-sprof samples the CPU while one mounted agent
;;;; drives 200 text turns through the production loop, then the flat report goes
;;;; to docs/profile.txt.  Nothing here is a threshold; it is the "which function
;;;; is hot" answer the plan asks for.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(require :sb-sprof)
(handler-bind ((warning #'muffle-warning))
  (asdf:load-system "eikonal.harness.test-support.scenario"))

(defparameter *checkout*
  (truename (merge-pathnames "../" (directory-namestring *load-truename*))))

(defparameter *out* (merge-pathnames "docs/profile.txt" *checkout*))

(defun run-samples ()
  "Drive 200 text turns on one mounted agent so the loop itself is sampled.

Building a tree per scenario (what RUN-SCENARIO does) would sample tree setup,
not the turn path; one agent answering 200 times keeps the samples where the plan
wants them: request assembly, rendering, session appends."
  (let* ((scenario
           (list :id :profile-text :tools ()
                 :script (loop repeat 200 collect (list :text "done"))))
         (script (loop for form in (getf scenario :script)
                       collect (eikonal.harness.test-support.scenario::script-entry
                                form nil))))
    (multiple-value-bind (ctx harness agent)
        (eikonal.harness.test-support.scenario::%mount scenario)
      (declare (ignore harness))
      (eikonal.harness.native.llm:llm-register-adapter
       ctx (list "scenario")
       (make-instance 'eikonal.harness.test-support.scenario::scenario-adapter
                      :script script))
      (dotimes (index 200)
        (declare (ignore index))
        (eikonal.harness.boot.turn:run-turn agent "go")))))

(defun main ()
  (sb-sprof:reset)
  (sb-sprof:with-profiling (:max-samples 2000 :sample-interval 0.001
                            :report nil :mode :cpu)
    (run-samples))
  (with-open-file (stream *out* :direction :output :if-exists :supersede
                                 :if-does-not-exist :create)
    (format stream "PROFILE date=~a suite=run-turn/text mode=cpu samples=~a~%~%"
            (multiple-value-bind (s m h d mo y) (decode-universal-time (get-universal-time))
              (declare (ignore s m h))
              (format nil "~4,'0d-~2,'0d-~2,'0d" y mo d))
            (or (ignore-errors (sb-sprof::samples-trace-count sb-sprof::*samples*))
                "?"))
    (sb-sprof:report :type :flat :stream stream :max 40))
  (format t "~&PROFILE written to ~a~%" *out*))

(main)
