;;;; suite.lisp --- the attempt state machine

(in-package #:eikonal.harness.credentials.deepseek-account/tests)

(def-suite account-attempt-suite :description "The account sign-in attempt state machine.")

(in-suite account-attempt-suite)

(defun attempt (id phase)
  (list :id id :phase phase))

(test the-phases-split-into-running-and-terminal
  (dolist (phase '(:initializing :waiting-browser :exchanging :committing))
    (is (attempt-active-p phase))
    (is (not (attempt-terminal-p phase))))
  (dolist (phase '(:succeeded :cancelled :expired :failed))
    (is (attempt-terminal-p phase))
    (is (not (attempt-active-p phase))))
  ;; The two sets together are the whole vocabulary, and do not overlap.
  (is (= (length +attempt-phases+)
         (+ (length +active-attempt-phases+)
            (length '(:succeeded :cancelled :expired :failed))))))

(test an-outcome-names-its-terminal-phase
  (is (eq :succeeded (attempt-phase-after-outcome :authorized)))
  (is (eq :cancelled (attempt-phase-after-outcome :denied)))
  ;; Only an expiry has a phase of its own.
  (is (eq :expired (attempt-phase-after-failure "expired")))
  (is (eq :failed (attempt-phase-after-failure "protocol")))
  (is (eq :failed (attempt-phase-after-failure nil))))

(test a-start-answers-a-running-attempt-or-begins-a-new-one
  ;; A closed provider refuses.
  (is (eq :refuse (getf (start-sign-in-decision (list :closed-p t)) :action)))
  ;; A running attempt answers the current state.
  (dolist (phase '(:initializing :waiting-browser :exchanging :committing))
    (is (eq :return-current
            (getf (start-sign-in-decision (list :attempt (attempt "a" phase))) :action))))
  ;; A settled attempt that has not finished is waited for.
  (is (eq :wait-previous
          (getf (start-sign-in-decision (list :attempt (attempt "a" :succeeded)
                                              :settled-p nil)) :action)))
  ;; Nothing running: begin.
  (is (eq :begin (getf (start-sign-in-decision (list :attempt (attempt "a" :succeeded)
                                                      :settled-p t)) :action)))
  (is (eq :begin (getf (start-sign-in-decision '()) :action))))

(test a-cancellation-only-aborts-the-named-attempt-and-never-a-committing-one
  ;; Another attempt's id is a no-op.
  (is (eq :no-op (getf (cancel-sign-in-decision
                        (list :attempt (attempt "a" :waiting-browser) :requested-id "b"))
                       :action)))
  ;; No attempt at all is a no-op.
  (is (eq :no-op (getf (cancel-sign-in-decision (list :requested-id "a")) :action)))
  ;; The committing phase is past the point where an abort is safe.
  (is (eq :no-abort (getf (cancel-sign-in-decision
                           (list :attempt (attempt "a" :committing) :requested-id "a"))
                          :action)))
  ;; Every other running phase aborts.
  (dolist (phase '(:initializing :waiting-browser :exchanging))
    (is (eq :abort (getf (cancel-sign-in-decision
                          (list :attempt (attempt "a" phase) :requested-id "a"))
                         :action)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'account-attempt-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness DeepSeek account attempt Common Lisp port~%"
            passed)
    (unless passed
      (error "The account attempt test suite failed."))
    passed))
