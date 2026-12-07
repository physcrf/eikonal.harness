;;; Smoke scenarios in the data-only form (RH2.2): one plist per scenario, read
;;; by RUN-SCENARIO-FILES.  They exercise the same runner as core.lisp without
;;; loading code.

(:id :sexp-text-only
 :description "the .sexp form: a text answer closes a turn"
 :tags (:deterministic :smoke)
 :tools ()
 :script ((:text "done"))
 :expect ((:turn-status :completed)
          (:tool-calls 0)
          (:closed-turn)
          (:answer-contains "done")))

(:id :sexp-tool-failure
 :description "the .sexp form: a failing tool is a visible result error"
 :tags (:deterministic :smoke)
 :tools ((:name "flaky" :reply "never" :fail-times 1 :error-code "SERVICE_UNAVAILABLE"))
 :script ((:tool-call "c1" "flaky" ())
          (:text "saw the error"))
 :expect ((:turn-status :completed)
          (:tool-calls 1)
          (:tool-result-error "c1" t)
          (:closed-turn)))
