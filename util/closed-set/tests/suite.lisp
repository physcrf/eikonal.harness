;;;; suite.lisp --- the set, its predicate, and the exhaustive dispatcher

(in-package #:eikonal.harness.util.closed-set/tests)

(def-suite closed-set-suite :description "Closed sets and their dispatchers.")

(in-suite closed-set-suite)

(define-closed-set +outcomes+ outcome-p ("done" "failed" "cancelled"))

(define-closed-dispatch describe-outcome (outcome) +outcomes+
  ("done" "finished")
  ("failed" "broke")
  ("cancelled" "stopped"))

;; A keyword set, to pin that the dispatcher compares with `eq' for non-strings.
(define-closed-set +modes+ mode-p (:read :write))

(define-closed-dispatch describe-mode (mode) +modes+
  (:read "read")
  (:write "write"))

;;; ---------------------------------------------------------------------------
;;; The set
;;;

(test the-set-and-its-predicate-agree
  (is (equal '("done" "failed" "cancelled") +outcomes+))
  (is (outcome-p "done"))
  (is (not (outcome-p "DONE")))
  (is (not (outcome-p nil)))
  (is (mode-p :read))
  (is (not (mode-p "read"))))

;;; ---------------------------------------------------------------------------
;;; The dispatcher
;;;

(test a-listed-value-is-dispatched
  (is (equal "finished" (describe-outcome "done")))
  (is (equal "broke" (describe-outcome "failed")))
  (is (equal "read" (describe-mode :read))))

(test an-unlisted-value-signals-instead-of-falling-through
  (let ((message (refusal-of (lambda () (describe-outcome "paused")))))
    (is (search "DESCRIBE-OUTCOME: \"paused\" is not one of" message))
    (is (search "\"done\"" message))))

;;; ---------------------------------------------------------------------------
;;; Completeness is enforced at macroexpansion
;;;

(test a-missing-clause-fails-to-compile
  ;; The whole point: add a member to the set, forget its clause, and the *compiler* says so.
  (define-closed-set +three+ three-p ("a" "b" "c"))
  (let ((message (refusal-of (lambda ()
                               (macroexpand-1
                                '(define-closed-dispatch only-two (value) +three+
                                   ("a" 1)
                                   ("b" 2)))))))
    (is (search "ONLY-TWO does not handle \"c\"" message))))

(test a-clause-that-is-not-a-member-fails-to-compile
  ;; The other direction: a typo in a clause head would otherwise be a branch that never fires.
  (let ((message (refusal-of (lambda ()
                               (macroexpand-1
                                '(define-closed-dispatch typo (value) +three+
                                   ("a" 1)
                                   ("b" 2)
                                   ("c" 3)
                                   ("d" 4)))))))
    (is (search "TYPO handles \"d\"" message))))

(test an-unbound-set-fails-to-compile
  (is (search "is not a closed set"
              (refusal-of (lambda ()
                            (macroexpand-1
                             '(define-closed-dispatch nowhere (value) +nope+
                               ("a" 1))))))))

(eikonal.harness.util.test-support:define-test-runner run-tests closed-set-suite "Harness closed set Common Lisp port")
