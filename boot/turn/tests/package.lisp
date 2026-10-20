;;;; package.lisp --- test package for the shared turn API

(defpackage #:eikonal.harness.boot.turn/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.boot.turn
                #:normalize-agent-preset
                #:run-turn
                #:turn-transcript
                #:session-answer)
  (:export #:run-tests #:turn-suite))
