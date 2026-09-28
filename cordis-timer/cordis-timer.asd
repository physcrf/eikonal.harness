(defsystem "cordis-timer"
  :description "Common Lisp port of the Cordis disposable timer helpers"
  :long-description
  "Port of @deepseek-ai/cordis-plugin-timer from TypeScript to Common Lisp.

The service mixes six helpers onto the context, so a plugin reaches them the way it
reaches any other service member, and every timer it hands out is registered as an
effect of the fiber that asked for it.

Two parts of the original change shape.  Its promise and async-iterator forms have
no counterpart in a synchronous port, so `timeout` and `interval` take either a
callback or a number — the number parks the caller instead of awaiting.  Its
callable-function-with-a-`dispose`-property is a SCHEDULED structure here,
because a Common Lisp function carries no properties.

Timers themselves are SBCL's, whose callbacks run on a timer thread; see
src/timer.lisp for what that means for the port's single-threaded contract."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "timer"))))
  :in-order-to ((test-op (test-op "cordis-timer/tests"))))

(defsystem "cordis-timer/tests"
  :description "FiveAM test suite for the Cordis timer Common Lisp port"
  :depends-on ("cordis-timer" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "timer"))))
  :perform (test-op (operation component)
             (symbol-call '#:cordis-timer/tests '#:run-tests)))
