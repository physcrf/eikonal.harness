;;;; index.lisp --- the policy toggles, tested without entering a real debugger

(in-package #:eikonal.harness.util.debug-policy/tests)

(in-suite debug-policy-suite)

(defun sample-condition ()
  (make-condition 'simple-error :format-control "policy probe"))

(test the-policy-value-toggles-the-decision
  (is (eq :invoke-debugger (debug-policy-action :policy t)))
  (is (eq :invoke-debugger (debug-policy-action :policy :on)))
  (is (eq :delegate (debug-policy-action :policy nil)))
  (is (eq :delegate (debug-policy-action :policy :off)))
  ;; The explicit ENABLED override wins, which is what a caller uses when the
  ;; environment is not the question.
  (is (eq :invoke-debugger (debug-policy-action :policy nil :enabled t)))
  (is (eq :delegate (debug-policy-action :policy t :enabled nil))))

(test an-enabled-policy-invokes-the-debugger-and-a-disabled-one-delegates
  (let ((invoked nil)
        (delegated nil)
        (condition (sample-condition)))
    (let ((*debug-policy* t))
      (debug-policy-dispatch condition
                             (lambda (c h)
                               (declare (ignore c h))
                               (setf delegated t))
                             :invoke (lambda (c)
                                       (is (eq c condition))
                                       (setf invoked t)))
      (is (not (null invoked)))
      (is (not delegated)))
    (let ((invoked nil)
          (*debug-policy* nil))
      (debug-policy-dispatch condition
                             (lambda (c h)
                               (declare (ignore c h))
                               (setf delegated t))
                             :invoke (lambda (c)
                                       (declare (ignore c))
                                       (setf invoked t)))
      (is (not (null delegated)))
      (is (not invoked)))))

(test installing-the-hook-makes-it-the-global-debugger-hook
  (let ((calls '())
        (previous-called nil)
        (condition (sample-condition)))
    (unwind-protect
         (progn
           ;; A boot suite may have installed the hook before this suite ran.
           (uninstall-debug-policy)
           (is (null *debug-policy-installed-p*))
           (install-debug-policy :policy nil :start-slynk nil
                                 :invoke (lambda (c) (push c calls)))
           (is (not (null *debug-policy-installed-p*)))
           (is (functionp *debugger-hook*))
           ;; Disabled: the previous hook is called, not the debugger.
           (let ((*debug-policy* nil))
             (funcall *debugger-hook* condition
                      (lambda (c h)
                        (declare (ignore c h))
                        (setf previous-called t))))
           (is (not (null previous-called)))
           (is (null calls))
           ;; Enabled: the same installed hook invokes the debugger instead, so
           ;; the previous hook is not called a second time.
           (setf previous-called nil)
           (let ((*debug-policy* t))
             (funcall *debugger-hook* condition
                      (lambda (c h)
                        (declare (ignore c h))
                        (setf previous-called :again))))
           (is (equal (list condition) calls))
           (is (null previous-called)))
      (uninstall-debug-policy))
    (is (null *debug-policy-installed-p*))))

(test a-missing-slynk-does-not-fail-the-install
  ;; The host running the suite has no Slynk, so this exercises the no-op arm.
  ;; The assertion is about the contract, not about this host: the function
  ;; answers NIL and the policy install still succeeds.
  (is (or (null (maybe-start-slynk))
          (find-package :slynk)))
  (unwind-protect
       (progn
         (install-debug-policy :policy t :start-slynk t)
         (is (not (null *debug-policy-installed-p*)))
         (is (functionp *debugger-hook*)))
    (uninstall-debug-policy)))

(defun slynk-system-discoverable-p ()
  "Whether ASDF can find the SLYNK system without installing anything.

This is the fallback decision MAYBE-START-SLYNK itself makes: a CI host without
Slynk (the usual case) must answer NIL, and a host that carries it must load it.
Neither arm reaches Quicklisp or the network."
  (let* ((package (find-package :asdf))
         (find-system (and package (find-symbol "FIND-SYSTEM" package))))
    (and find-system
         (fboundp find-system)
         (handler-case (and (funcall find-system :slynk nil) t)
           (error () nil)))))

(test maybe-start-slynk-loads-it-when-asdf-can-find-it
  ;; CI-safe Slynk smoke: no network, no quicklisp install, no real client.
  ;; Without Slynk the documented fallback is NIL and the package stays absent.
  ;; With Slynk discoverable, the call must load the system; starting a server is
  ;; best-effort (port 0 lets the OS choose one) because the debugger hook does
  ;; not depend on the listener.
  (if (slynk-system-discoverable-p)
      (progn
        (maybe-start-slynk :port 0)
        (is (not (null (find-package :slynk)))))
      (progn
        (is (null (maybe-start-slynk :port 0)))
        (is (null (find-package :slynk))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests debug-policy-suite "The dev image's :debug policy")


(defun eikonal.harness.util.output-retention/tests::run-tests ()
  "Run the output-retention and debug-policy suites."
  (let ((retention (run 'eikonal.harness.util.output-retention/tests::output-retention-suite))
        (debug (run 'eikonal.harness.util.output-retention/tests::debug-policy-suite)))
    (explain! retention)
    (explain! debug)
    (unless (and (results-status retention) (results-status debug))
      (error "output-retention/debug-policy tests failed."))))
