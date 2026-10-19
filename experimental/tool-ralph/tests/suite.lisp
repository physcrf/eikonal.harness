;;;; suite.lisp --- the Ralph handoff rules

(in-package #:eikonal.harness.experimental.tool-ralph/tests)

(def-suite ralph-suite :description "The Ralph tool's handoff rules.")

(in-suite ralph-suite)

(defun report (&key (status :continue) (summary "one step") (evidence '("ran") )
                    (next-steps '("more")) (blocker ""))
  (list :status status :summary summary :evidence evidence
        :next-steps next-steps :blocker blocker))

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

(test the-configuration-defaults-to-the-shipped-policy
  (is (equal '(:subagent-provider "spawn" :max-rounds 256
               :max-handoff-chars 16384 :max-result-chars 16384)
             (resolve-ralph-config '())))
  (is (equal 8 (getf (resolve-ralph-config (list :max-rounds 8)) :max-rounds)))
  ;; Every numeric bound is a positive integer.
  (dolist (bad (list (list :max-rounds 0) (list :max-handoff-chars -1)
                     (list :max-result-chars 1.5)))
    (is (refused-p (lambda () (resolve-ralph-config bad))))))

(test the-normalized-text-rules
  (is (normalized-text-p "a step"))
  (is (not (normalized-text-p "")))
  (is (not (normalized-text-p " a step")))
  (is (normalized-list-p '()))
  (is (normalized-list-p '("one" "two")))
  (is (not (normalized-list-p '("one" ""))))
  (is (not (normalized-list-p "one"))))

(test a-continuing-report-needs-next-steps-and-no-blocker
  (is (eq :continue (getf (validated-round-report (report) 10000) :status)))
  (is (refused-p (lambda () (validated-round-report (report :next-steps '()) 10000))))
  (is (refused-p (lambda () (validated-round-report (report :blocker "stuck") 10000)))))

(test a-complete-report-needs-evidence-and-nothing-pending
  (is (eq :complete (getf (validated-round-report (report :status :complete
                                                          :next-steps '())
                                                  10000)
                          :status)))
  (is (refused-p (lambda () (validated-round-report (report :status :complete
                                                            :evidence '() :next-steps '())
                                                    10000))))
  (is (refused-p (lambda () (validated-round-report (report :status :complete) 10000)))))

(test a-blocked-report-needs-a-concrete-blocker
  (is (eq :blocked (getf (validated-round-report (report :status :blocked
                                                         :next-steps '()
                                                         :blocker "needs a key")
                                                 10000)
                         :status)))
  (is (refused-p (lambda () (validated-round-report (report :status :blocked
                                                            :next-steps '())
                                                    10000)))))

(test a-report-over-the-handoff-bound-is-refused
  (is (refused-p (lambda () (validated-round-report (report) 10)))))

(test the-round-outcome-ends-or-continues
  (is (eq :complete (getf (round-outcome (report :status :complete :next-steps '()) 2 5) :status)))
  (is (eq :blocked (getf (round-outcome (report :status :blocked :next-steps '()
                                                 :blocker "x") 1 5) :status)))
  ;; A continuing report before the last round continues.
  (is (eq :continue (getf (round-outcome (report) 2 5) :status)))
  ;; On the last allowed round it is budget-limited.
  (is (eq :budget-limited (getf (round-outcome (report) 5 5) :status)))
  ;; A child that answered nothing is a round failure, carrying the last report.
  (let ((outcome (round-failed-outcome 3 (report))))
    (is (eq :round-failed (getf outcome :status)))
    (is (= 3 (getf outcome :rounds-started)))
    (is (equal "one step" (getf (getf outcome :last-report) :summary)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'ralph-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness Ralph tool Common Lisp port~%"
            passed)
    (unless passed
      (error "The Ralph tool test suite failed."))
    passed))
