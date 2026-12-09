;;;; turn-bench.lisp --- deterministic turn overhead, no provider and no network.
;;;;
;;;;   sbcl --non-interactive --load eval/turn-bench.lisp
;;;;
;;;; The scenario suite answers "does the turn do the right thing"; this answers
;;;; "what does one turn cost on this machine".  Each scenario is mounted afresh
;;;; (the tree, the agent, the session), driven through the same RUN-TURN the
;;;; editor uses, and timed; the median of three runs is printed beside the
;;;; scenario's own pass/fail.  It is a report, not a gate: a slow machine is not
;;;; a correctness failure.  A failing scenario still exits non-zero, because a
;;;; benchmark over broken turns is not a baseline.

(cl:in-package #:cl-user)

(load (merge-pathnames "../tools/bootstrap.lisp" *load-truename*))

(handler-bind ((warning #'muffle-warning))
  (ql:quickload "eikonal.harness.test-support.scenario" :silent t))

(setf eikonal.harness.test-support.scenario::*bwrap-ok-p*
      (let ((value (uiop:getenv "HARNESS_BWRAP_OK")))
        (and value (string= value "1"))))

(defparameter *runs* 3
  "Measured runs per scenario.  The first, untimed pass warms the code paths.")

(defparameter *eval-directory*
  (uiop:pathname-directory-pathname (truename *load-truename*))
  "The eval/ directory this file lives in.")

(defun load-scenarios ()
  "Register the two scenario files without running them."
  (eikonal.harness.test-support.scenario:clear-scenarios)
  (load (merge-pathnames "scenarios/core.lisp" *eval-directory*))
  (with-open-file (stream (merge-pathnames "scenarios/smoke.sexp" *eval-directory*)
                          :direction :input)
    (loop for form = (read stream nil :eof)
          until (eq form :eof)
          do (eikonal.harness.test-support.scenario:register-scenario form))))

(defun elapsed-ms (start)
  "Milliseconds from START (GET-INTERNAL-REAL-TIME) to now."
  (round (* 1000 (- (get-internal-real-time) start))
         internal-time-units-per-second))

(defun median (values)
  "The middle of VALUES (sorted copy)."
  (let* ((sorted (sort (copy-list values) #'<))
         (length (length sorted)))
    (nth (floor length 2) sorted)))

(let ((scenarios (progn (load-scenarios)
                        (eikonal.harness.test-support.scenario:scenarios)))
      (failures 0)
      (total 0))
  ;; One warm pass: the first mount compiles nothing, but it does fill caches the
  ;; editor's first turn also pays for.
  (dolist (scenario scenarios)
    (eikonal.harness.test-support.scenario:run-scenario scenario))
  (dolist (scenario scenarios)
    (let ((id (getf scenario :id))
          (times '())
          (status nil))
      (dotimes (run *runs*)
        (declare (ignore run))
        (let ((start (get-internal-real-time)))
          (setf status (getf (eikonal.harness.test-support.scenario:run-scenario
                              scenario)
                             :status))
          (push (elapsed-ms start) times)))
      (let ((median (median times)))
        (incf total median)
        (unless (eq status :pass) (incf failures))
        (format t "~&TURN-BENCH ~a status=~(~a~) median-ms=~d runs-ms=~{~d~^,~}~%"
                id status median (reverse times)))))
  (format t "~&TURN-BENCH-TOTAL scenarios=~d failures=~d median-sum-ms=~d~%"
          (length scenarios) failures total)
  (uiop:quit (if (zerop failures) 0 1)))
