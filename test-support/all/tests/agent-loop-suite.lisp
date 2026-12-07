;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; One suite for the four upstream cases.  The fixtures are the original's own:
;;;; a user message builder, and the structural comparisons the cases make.

(in-package #:eikonal.harness.test-support.agent-loop-testkit/tests)

(def-suite agent-loop-testkit-suite
  :description "The agent-loop test harness: the prerequisite spine, the production loop driver, and the two structural Inbox stubs.")

(in-suite agent-loop-testkit-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL compares conses pairwise but takes general vectors by identity, so a
pending list or a message holding an array would never match a literal one.  This
compares vectors element-wise and conses pairwise, in order, and falls back to
EQUAL — the comparison the agent-loop suite uses for the same reason."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun contains (needle haystack)
  "Whether NEEDLE appears in HAYSTACK."
  (and haystack (search needle haystack) t))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun message (text)
  "One user message holding TEXT, as the original's `message' fixture builds it."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :user)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'agent-loop-testkit-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-loop-testkit Common Lisp port~%" passed)
    (unless passed
      (error "The harness agent-loop-testkit test suite failed."))
    passed))
