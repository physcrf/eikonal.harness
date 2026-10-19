;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.credentials.deepseek-account
  (:use #:cl)
  (:export
   #:+attempt-phases+
   #:+active-attempt-phases+
   #:attempt-active-p
   #:attempt-terminal-p
   #:attempt-phase-after-outcome
   #:attempt-phase-after-failure
   #:start-sign-in-decision
   #:cancel-sign-in-decision
   #:+account-credential-key+))
