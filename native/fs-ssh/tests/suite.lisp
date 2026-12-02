;;;; suite.lisp --- containment, error codes, and confinement facts

(in-package #:eikonal.harness.native.fs-ssh/tests)

(def-suite fs-ssh-suite :description "The remote filesystem and sandbox decisions.")

(in-suite fs-ssh-suite)

;;; ---------------------------------------------------------------------------
;;; Containment
;;;

(test a-path-contains-itself-and-its-children
  (is (remote-contains-p "/w" "/w"))
  (is (remote-contains-p "/w" "/w/a"))
  (is (remote-contains-p "/w" "/w/a/b"))
  ;; A sibling that merely shares the prefix is not inside.
  (is (not (remote-contains-p "/w" "/w2/a")))
  (is (not (remote-contains-p "/w" "/etc"))))

(test containment-resolves-before-comparing
  ;; Spelling `..' inside the prefix must not smuggle a path out of the workspace.
  (is (not (remote-contains-p "/w" "/w/../etc/passwd")))
  (is (remote-contains-p "/w" "/w/./a/../b"))
  (is (not (remote-contains-p "/w" "/w/a/../../etc"))))

;;; ---------------------------------------------------------------------------
;;; Error codes
;;;

(test the-filesystem-error-vocabulary-is-closed
  (is (fs-error-code-p "FS_NOT_FOUND"))
  (is (fs-error-code-p "FS_AMBIGUOUS_EDIT"))
  (is (not (fs-error-code-p "FS_WAT")))
  (is (not (fs-error-code-p nil))))

;;; ---------------------------------------------------------------------------
;;; Confinement facts
;;;

(defun facts (&rest overrides)
  (append overrides (list "argv" (vector "/bin/sh") "enforcement" "full"
                          "denialSignatures" (vector "Permission denied")
                          "runnerFailureRules" (vector))))

(test confinement-facts-are-normalized
  (let ((validated (validate-sandbox-facts (facts))))
    (is (equal '("/bin/sh") (getf validated :argv)))
    (is (equal "full" (getf validated :enforcement)))
    (is (equal '("Permission denied") (getf validated :denial-signatures)))
    (is (null (getf validated :runner-failure-rules))))
  ;; Enforcement may also be partial.
  (is (equal "partial" (getf (validate-sandbox-facts (facts "enforcement" "partial")) :enforcement))))

(test a-runner-failure-rule-drops-the-members-it-does-not-state
  ;; Optional members are dropped, not defaulted: the answer must not claim a rule the helper never
  ;; stated.
  (let ((validated (validate-sandbox-facts
                    (facts "runnerFailureRules"
                           (vector (list "fatalSignatures" (vector "fatal")))))))
    (let ((rule (first (getf validated :runner-failure-rules))))
      (is (equal '("fatal") (getf rule :fatal-signatures)))
      (is (null (getf rule :allowed-exit-codes)))
      (is (null (getf rule :informational-lines)))))
  ;; A rule that states them keeps them.
  (let ((validated (validate-sandbox-facts
                    (facts "runnerFailureRules"
                           (vector (list "fatalSignatures" (vector "fatal")
                                         "allowedExitCodes" (vector 1 2)
                                         "informationalLines" (vector "note")))))))
    (let ((rule (first (getf validated :runner-failure-rules))))
      (is (equal '(1 2) (getf rule :allowed-exit-codes)))
      (is (equal '("note") (getf rule :informational-lines))))))

(test malformed-facts-are-refused
  (flet ((refused-p (value)
           (let ((caught nil))
             (handler-case (validate-sandbox-facts value) (error () (setf caught t)))
             caught)))
    (is (refused-p (facts "enforcement" "none")))
    (is (refused-p (facts "argv" (vector))))
    (is (refused-p (facts "argv" (vector 1))))
    (is (refused-p (facts "denialSignatures" "not-an-array")))
    (is (refused-p (facts "runnerFailureRules" (vector (list "fatalSignatures" (vector 1))))))
    (is (refused-p (facts "runnerFailureRules" (vector (list "fatalSignatures" (vector "f")
                                                            "allowedExitCodes" (vector 1.5))))))
    (is (refused-p "not an object"))))

(test an-unavailable-sandbox-names-its-mode
  (is (equal "sandbox (workspace-write) unavailable: no bubblewrap"
             (sandbox-unavailable-text :workspace-write "no bubblewrap"))))

(eikonal.harness.util.test-support:define-test-runner run-tests fs-ssh-suite "Harness remote filesystem Common Lisp port")
