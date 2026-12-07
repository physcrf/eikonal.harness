;;;; package.lisp --- test package for the shared turn API

(defpackage #:eikonal.harness.boot.turn/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.boot.turn
                #:normalize-agent-preset
                #:run-turn
                #:last-turn-checkpoint
                #:last-turn-checkpoint-seq
                #:rollback-to-checkpoint
                #:turn-metrics
                #:turn-transcript
                #:session-answer)
  (:export #:run-tests #:turn-suite))
