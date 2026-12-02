;;;; debug-policy.lisp --- the image entry's two failure paths, without a debugger
;;;;
;;;; P6's leftovers asked for an end-to-end proof that the image's `--debug'
;;;; policy reaches the documented P4 hook while `--prod' stays fail-closed.  A
;;;; real boot failure in `--debug' would enter SBCL's interactive debugger, so
;;;; the fault is injected through *START-FUNCTION*: the injected function calls
;;;; the same EIKONAL.HARNESS.UTIL.DEBUG-POLICY:INSTALL-DEBUG-POLICY the driver
;;;; calls, passes the `:invoke' test seam a stub that records the condition and
;;;; throws, and then signals the injected fault.  That is the documented hook
;;;; being reached; no debugger session, no full tree, no subprocess.
;;;;
;;;; The `--prod' case installs the same P4 hook with the policy disabled and
;;;; asserts the entry returns 1 after printing the failure without ever calling
;;;; the debugger stub.  Both cases restore the global hook and policy slots they
;;;; touch, so the rest of the suite sees the state it started with.

(in-package #:eikonal.harness.boot.delivery/tests)

(in-suite delivery-suite)

(defmacro with-debug-state-restored (&body body)
  "Run BODY, then restore the global debugger hook and policy slots.

The P4 hook and its delivery fallback are both global.  Saving the internal
`*DEBUG-POLICY-PREVIOUS-HOOK*' as well (it is not exported) means a suite that
already installed its own hook is restored exactly, not uninstalled."
  `(let ((saved-hook *debugger-hook*)
         (saved-delivery-policy *debug-policy*)
         (saved-util-policy eikonal.harness.util.debug-policy:*debug-policy*)
         (saved-installed eikonal.harness.util.debug-policy:*debug-policy-installed-p*)
         (saved-previous eikonal.harness.util.debug-policy::*debug-policy-previous-hook*))
     (unwind-protect (progn ,@body)
       (setf *debugger-hook* saved-hook
             *debug-policy* saved-delivery-policy
             eikonal.harness.util.debug-policy:*debug-policy* saved-util-policy
             eikonal.harness.util.debug-policy:*debug-policy-installed-p* saved-installed
             eikonal.harness.util.debug-policy::*debug-policy-previous-hook* saved-previous))))

(defun injected-boot-fault ()
  "A fresh condition the fake START signals after wiring the P4 hook."
  (make-condition 'simple-error :format-control "injected boot fault"))

(test prod-entry-fails-closed-without-reaching-the-debugger
  ;; --prod: the entry reports the boot failure and returns 1.  The P4 hook is
  ;; installed (the real driver installs it before its first mount), but the
  ;; production path never hands the condition to a debugger.
  (with-debug-state-restored
    (let* ((fault (injected-boot-fault))
           (calls '())
           (*start-function*
             (lambda (options)
               (declare (ignore options))
               (eikonal.harness.util.debug-policy:install-debug-policy
                :policy nil :start-slynk nil
                :invoke (lambda (condition)
                          (push condition calls)))
               (error fault))))
      (let* (status
             (output (with-output-to-string (out)
                       (let ((*standard-output* out)
                             (*error-output* out))
                         (setf status (main '("--prod")))))))
        (is (= 1 status))
        (is (search "boot failed" output))
        (is (null calls))
        (is (eq :prod (debug-policy)))))))

(test debug-entry-reaches-the-documented-p4-hook
  ;; --debug: the same injected fault goes through INSTALL-DEBUG-POLICY with the
  ;; policy enabled, so the entry's INVOKE-DEBUGGER reaches the P4 hook.  The
  ;; hook's `:invoke' seam is a throwing stub, which is how the test avoids a
  ;; real debugger.  Reaching the stub is the assertion the doc makes.
  (with-debug-state-restored
    (let* ((fault (injected-boot-fault))
           (calls '())
           (*start-function*
             (lambda (options)
               (declare (ignore options))
               (eikonal.harness.util.debug-policy:install-debug-policy
                :policy t :start-slynk nil
                :invoke (lambda (condition)
                          (push condition calls)
                          (throw 'debug-policy-hook condition)))
               (error fault)))
           (caught nil)
           (output (with-output-to-string (out)
                     (let ((*standard-output* out)
                           (*error-output* out)
                           ;; The suite runs under SBCL's --non-interactive,
                           ;; which installs DEBUGGER-DISABLED-HOOK in
                           ;; SB-EXT:*INVOKE-DEBUGGER-HOOK* and bypasses the
                           ;; standard hook.  Bind it away for the duration of
                           ;; the call so INVOKE-DEBUGGER consults
                           ;; *DEBUGGER-HOOK* exactly as an interactive image
                           ;; does; this is the documented P4 contract under
                           ;; test, not a production override.
                           (sb-ext:*invoke-debugger-hook* nil))
                       (setf caught
                             (catch 'debug-policy-hook
                               (main '("--debug"))))))))
      (is (search "boot failed" output))
      ;; The entry selected :debug and the P4 hook is global and enabled.
      (is (eq :debug (debug-policy)))
      (is (eq t eikonal.harness.util.debug-policy:*debug-policy*))
      (is (not (null eikonal.harness.util.debug-policy:*debug-policy-installed-p*)))
      ;; The injected condition reached the documented hook's INVOKE seam, and
      ;; the debugger path is what unwound past the entry's status return.
      (is (equal (list fault) calls))
      (is (eq fault caught)))))
