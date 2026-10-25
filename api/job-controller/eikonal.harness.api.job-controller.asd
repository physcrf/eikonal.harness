(defsystem "eikonal.harness.api.job-controller"
  :description "Common Lisp port of the job controller's roster projection"
  :long-description
  "Port of @deepseek-ai/dsh-api-job-controller's roster decisions.

ROWS.LISP states which lifecycle events refresh a session's visible job set, what one
roster frame carries, and how a burst coalesces into one frame.  OBSERVE.LISP states the
observation frames: the terminal test, the resume offset, and the byte budget.

Not ported: the Remote stream carrier, the output observer's framing, and the kill
request; those are compositions over these decisions.

Components load in the order PACKAGE, ROWS, OBSERVE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "rows")
                             (:file "observe"))))
  :in-order-to ((test-op (test-op "eikonal.harness.api.job-controller/tests"))))

(defsystem "eikonal.harness.api.job-controller/tests"
  :description "FiveAM test suite for the job controller roster port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.api.job-controller" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.api.job-controller/tests '#:run-tests)))
