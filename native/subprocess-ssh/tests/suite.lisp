;;;; suite.lisp --- environments and exit facts

(in-package #:eikonal.harness.native.subprocess-ssh/tests)

(def-suite subprocess-ssh-suite :description "The remote subprocess provider's decisions.")

(in-suite subprocess-ssh-suite)

;;; ---------------------------------------------------------------------------
;;; Environments
;;;

(test an-absent-environment-stays-absent
  ;; NIL is "the spawn stated no environment", not "an empty environment": the remote keeps its own.
  (is (null (remote-environment nil))))

(test a-stated-value-is-carried-and-a-missing-one-is-unset
  (let ((environment (remote-environment '(("PATH" . "/bin") ("LANG" . nil)))))
    (is (equal '(("PATH" . "/bin") ("LANG" . :null)) environment))
    ;; The distinction is the point: `LANG' is present with a tombstone, so the remote unsets it
    ;; rather than inheriting its own.
    (is (assoc "LANG" environment :test #'equal))
    (is (eq :null (cdr (assoc "LANG" environment :test #'equal))))
    ;; A variable the call never names is simply absent.
    (is (null (assoc "HOME" environment :test #'equal)))))

(test a-malformed-environment-is-refused
  (is (search "names must be non-empty strings" (refusal-of (lambda () (remote-environment '(("" . "x")))))))
  (is (search "must be a string or nil" (refusal-of (lambda () (remote-environment '(("X" . 1))))))))

;;; ---------------------------------------------------------------------------
;;; Exit facts
;;;

(test a-normal-exit-carries-its-code-and-no-signal
  (is (equal '(:exit-code 0 :signal nil) (remote-outcome 0 nil)))
  (is (equal '(:exit-code 2 :signal nil) (remote-outcome 2 nil))))

(test a-signal-death-carries-its-signal-and-no-code
  (is (equal '(:exit-code nil :signal "SIGKILL") (remote-outcome nil "SIGKILL"))))

(test malformed-exit-facts-are-refused
  (is (search "exit code must be an integer or nil" (refusal-of (lambda () (remote-outcome "0" nil)))))
  (is (search "signal must be a string or nil" (refusal-of (lambda () (remote-outcome 0 9))))))

(test remote-exit-facts-are-read-from-the-wire
  (is (equal '(:exit-code 1 :signal nil)
             (remote-exit-facts (list "exitCode" 1 "signal" nil))))
  (is (equal '(:exit-code nil :signal "SIGTERM")
             (remote-exit-facts (list "exitCode" nil "signal" "SIGTERM"))))
  (is (search "exit facts must be an object"
              (refusal-of (lambda () (remote-exit-facts "nope"))))))

(eikonal.harness.util.test-support:define-test-runner run-tests subprocess-ssh-suite "Harness remote subprocess Common Lisp port")
