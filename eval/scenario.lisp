;;;; scenario.lisp --- run the deterministic scenario set (RH2.2).
;;;;
;;;;   sbcl --non-interactive --load eval/scenario.lisp
;;;;
;;;; No provider and no network: every model answer and tool body is scripted.

(cl:in-package #:cl-user)
(load (merge-pathnames "../tools/bootstrap.lisp" *load-truename*))
(handler-bind ((warning #'muffle-warning))
  (ql:quickload "eikonal.harness.test-support.scenario" :silent t))

(setf eikonal.harness.test-support.scenario::*bwrap-ok-p*
      (let ((value (uiop:getenv "HARNESS_BWRAP_OK")))
        (and value (string= value "1"))))

(let ((summary (eikonal.harness.test-support.scenario:run-scenario-files
                (list (merge-pathnames "scenarios/core.lisp" *load-truename*)
                      (merge-pathnames "scenarios/smoke.sexp" *load-truename*)))))
  (uiop:quit (if (zerop (getf summary :failed)) 0 1)))
