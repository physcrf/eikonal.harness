;;;; package.lisp --- the scenario vocabulary

(defpackage #:eikonal.harness.test-support.scenario
  (:use #:cl)
  (:export #:define-scenario
           #:register-scenario
           #:clear-scenarios
           #:scenarios
           #:run-scenario
           #:run-scenarios
           #:run-scenario-files))
