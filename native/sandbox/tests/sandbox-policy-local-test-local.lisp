;;;; local.lisp --- the provider cases: selection, the wrap, its facts, and its refusals

(in-package #:eikonal.harness.native.sandbox-local/tests)

(in-suite sandbox-local-suite)

;;; ---------------------------------------------------------------------------
;;; The wrap
;;; ---------------------------------------------------------------------------

(test the-wrap-is-the-runner-the-profile-a-separator-and-the-callers-argv
  (let* ((provider (make-provider :chain '(:bwrap) :probe-bwrap (lambda () t)))
         (confined (confine provider :mode :read-only :workspace-root "/ws"
                            :argv #("bash" "-c" "echo hi"))))
    (is (same #("bwrap"
                "--ro-bind" "/" "/"
                "--dev" "/dev"
                "--unshare-ipc"
                "--unshare-pid"
                "--unshare-net"
                "--proc" "/proc"
                "--tmpfs" "/run"
                "--tmpfs" "/tmp/.X11-unix"
                "--new-session"
                "--die-with-parent"
                "--"
                "bash" "-c" "echo hi")
              (getf confined :argv)))
    (is (eq :full (getf confined :enforcement)))
    (is (same #("read-only file system") (getf confined :denial-signatures)))
    (is (same #((:fatal-signatures #("bwrap: ")))
              (getf confined :runner-failure-rules)))))

(test a-workspace-write-wrap-carries-the-modes-grants
  (let* ((provider (make-provider :chain '(:bwrap) :probe-bwrap (lambda () t)))
         (confined (confine provider :mode :workspace-write :workspace-root "/ws"
                            :argv #("bash" "-c" "true"))))
    (is (same #("bwrap"
                "--ro-bind" "/" "/"
                "--dev" "/dev"
                "--unshare-ipc"
                "--unshare-pid"
                "--unshare-net"
                "--proc" "/proc"
                "--tmpfs" "/run"
                "--tmpfs" "/tmp/.X11-unix"
                "--new-session"
                "--die-with-parent"
                "--tmpfs" "/tmp"
                "--bind" "/ws" "/ws"
                "--"
                "bash" "-c" "true")
              (getf confined :argv)))))

(test the-argv-is-a-fresh-vector-and-the-callers-argv-is-untouched
  (let* ((provider (make-provider :chain '(:bwrap) :probe-bwrap (lambda () t)))
         (argv #("bash" "-c" "true"))
         (confined (confine provider :argv argv)))
    (is (vectorp (getf confined :argv)))
    (is (not (eq argv (getf confined :argv))))
    (is (same #("bash" "-c" "true") argv))))

(test the-workspace-root-is-canonicalized-before-the-profile-is-built
  ;; Upstream's `confine' resolves the policy root with `canonicalPath' before
  ;; either branch builds a profile, so a symlinked root binds the RESOLVED path.
  ;; The provider used to hand the caller's spelling through untouched, which
  ;; would let the bwrap grant drift from the fs fence's canonical allow-list.
  (let* ((target (make-scratch-dir-name))
         (link (namestring (make-scratch-path "dsh-sandbox-local-link"))))
    (unwind-protect
         (progn
           (sb-posix:symlink target link)
           (let* ((provider (make-provider :chain '(:bwrap) :probe-bwrap (lambda () t)))
                  (confined (confine provider :mode :workspace-write :workspace-root link
                                     :argv #("bash" "-c" "true")))
                  (args (getf confined :argv))
                  (index (position "--bind" args :test #'string=))
                  (resolved (eikonal.harness.native.sandbox:canonical-path link)))
             ;; The seam really is exercised: the link resolves elsewhere.
             (is (not (equal link resolved)))
             ;; The bind's two sides name the resolved root, not the link.
             (is (equal (list "--bind" resolved resolved)
                        (loop for offset from index below (+ index 3)
                              collect (aref args offset))))))
      (ignore-errors (sb-posix:unlink link)))))

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(test the-chain-verdict-is-cached-for-the-service-s-lifetime
  (let* ((calls 0)
         (provider (make-provider :chain '(:bwrap)
                                  :probe-bwrap (lambda () (incf calls) t))))
    (confine provider)
    (confine provider)
    (is (= 1 calls))
    (is (equal (list :runner :bwrap :enforcement :full)
               (local-sandbox-provider-selected-runner provider)))))

(test a-chain-with-no-usable-runner-fails-closed-on-every-call
  (let ((provider (make-provider :chain '(:bwrap) :probe-bwrap (lambda () nil))))
    (let ((condition (signalled-condition (lambda () (confine provider)))))
      (is (typep condition 'sandbox-unavailable-error))
      (is (string= +sandbox-unavailable-code+
                   (eikonal.harness.native.llm:harness.error.code condition))))
    ;; The cached verdict must not soften into a wrap on the next call.
    (is (typep (signalled-condition (lambda () (confine provider)))
               'sandbox-unavailable-error))
    (is (eq :unavailable (local-sandbox-provider-selected-runner provider)))))

(test a-platform-with-no-chain-fails-closed
  (let ((provider (make-provider :platform :darwin)))
    (is (null (platform-runner-chain provider)))
    (is (typep (signalled-condition (lambda () (confine provider)))
               'sandbox-unavailable-error))))

(test a-stated-chain-cannot-name-a-runner-this-port-cannot-probe
  (let ((provider (make-provider :chain '(:landlock)
                                 :probe-bwrap (lambda () t))))
    ;; `landlock' is not ported, so its probe answers NIL and the chain is exhausted.
    (is (typep (signalled-condition (lambda () (confine provider)))
               'sandbox-unavailable-error))))

;;; ---------------------------------------------------------------------------
;;; The configured runner
;;; ---------------------------------------------------------------------------

(test a-configured-runner-is-used-verbatim-and-asserts-full-enforcement
  (let* ((provider (make-provider
                    :platform :darwin ; a chainless platform: no selection is consulted
                    :config (list :runner-command #("myrunner" "-x")
                                  :runner-failure-signatures #("myrunner: "))))
         (confined (confine provider :mode :read-only :workspace-root "/ws"
                            :argv #("bash" "-c" "true"))))
    (is (same #("myrunner" "-x"
                "--ro-bind" "/" "/"
                "--dev" "/dev"
                "--unshare-ipc"
                "--unshare-pid"
                "--unshare-net"
                "--proc" "/proc"
                "--tmpfs" "/run"
                "--tmpfs" "/tmp/.X11-unix"
                "--new-session"
                "--die-with-parent"
                "--"
                "bash" "-c" "true")
              (getf confined :argv)))
    (is (eq :full (getf confined :enforcement)))
    (is (same #("read-only file system" "permission denied")
              (getf confined :denial-signatures)))
    (is (same #((:fatal-signatures #("myrunner: ")))
              (getf confined :runner-failure-rules)))
    (is (eq :unset (local-sandbox-provider-selected-runner provider)))))

;;; ---------------------------------------------------------------------------
;;; The configuration refusals
;;; ---------------------------------------------------------------------------

(test a-custom-runner-without-its-signatures-is-refused
  (let ((condition (plug-provider (list :runner-command #("myrunner")))))
    (is (typep condition 'runner-without-signatures-error))
    (is (signalled-with "runnerCommand requires at least one runnerFailureSignatures entry"
                        (lambda () (error condition))))))

(test signatures-without-a-custom-runner-are-refused
  (let ((condition (plug-provider (list :runner-failure-signatures #("myrunner: ")))))
    (is (typep condition 'runner-signatures-without-runner-error))
    (is (signalled-with "runnerFailureSignatures requires runnerCommand"
                        (lambda () (error condition))))))

(test a-blank-or-multi-line-signature-is-refused
  ;; Upstream's four cases: blank, newline-split, and carriage-return-split.
  (dolist (signature (list "   " ""
                           (format nil "one~%two")
                           (format nil "one~Ctwo" #\Return)))
    (let ((condition (plug-provider
                      (list :runner-command #("myrunner")
                            :runner-failure-signatures (vector signature)))))
      (is (typep condition 'invalid-runner-signature-error))
      (is (signalled-with "runnerFailureSignatures entries must be non-empty single-line strings"
                          (lambda () (error condition)))))))

(test a-zero-probe-bound-is-refused
  (let ((condition (plug-provider (list :probe-timeout-ms 0))))
    (is (typep condition 'invalid-probe-timeout-error))
    (is (signalled-with "probeTimeoutMs must be a positive finite number"
                        (lambda () (error condition))))))

(test a-valid-configuration-resolves-its-defaults-and-its-values
  (let ((provider (plug-provider '())))
    (is (typep provider 'local-sandbox-provider))
    (is (null (local-sandbox-provider-runner-command provider)))
    (is (zerop (length (local-sandbox-provider-configured-runner-failure-signatures provider))))
    (is (= +default-probe-timeout-ms+
           (local-sandbox-provider-probe-timeout-ms provider))))
  (let ((provider (plug-provider (list :probe-timeout-ms 1234))))
    (is (= 1234 (local-sandbox-provider-probe-timeout-ms provider)))))

(test the-service-registers-under-the-seam-s-own-name
  ;; The seam's name is the handle: the provider is published under
  ;; +SANDBOX-SERVICE-NAME+, which is why a consumer reads that constant rather
  ;; than the provider's class name.  The source suite asserted the plugin's
  ;; registration metadata; the native case asserts the same lifetime
  ;; behaviorally — the reachable instance confines, and disposing the mount's
  ;; fiber withdraws the key.
  (multiple-value-bind (ctx fiber) (mount-fiber '())
    (let ((provider (service-provider ctx)))
      (setf (local-sandbox-provider-internals provider)
            (list :chain '(:bwrap) :probe-bwrap (lambda () t)))
      (is (eq :full (getf (confine provider) :enforcement)))
      (host:fiber-dispose fiber)
      (is (null (handler-case (service-provider ctx) (error () nil)))))))

;;; ---------------------------------------------------------------------------
;;; The probe itself
;;; ---------------------------------------------------------------------------

(test probe-status-answers-the-exit-status-and-collapses-a-missing-program
  (is (eql 0 (probe-status #("true") 5000)))
  (is (not (eql 0 (probe-status #("false") 5000))))
  (is (null (probe-status #("this-program-does-not-exist-anywhere") 5000))))

(test the-probe-bound-cuts-a-runner-short-and-leaves-nothing-behind
  (let ((start (get-internal-real-time)))
    (is (null (probe-status #("sleep" "30") 300)))
    (is (< (- (get-internal-real-time) start)
           (* 5 internal-time-units-per-second)))))

;;; ---------------------------------------------------------------------------
;;; The host-dependence, stated honestly
;;; ---------------------------------------------------------------------------
;;; This is the one case whose answer depends on the machine: whether bubblewrap
;;; can create its profile here.  Both honest outcomes are asserted, so the case is
;;; a real check either way — a host that can confine must really confine (the
;;; wrapped command runs, and a write outside the grant is refused with the
;;; backend's own denial dialect), and a host that cannot must fail closed rather
;;; than run unconfined.

(test the-host-either-really-confines-with-bwrap-or-refuses-to-wrap
  (if (default-probe-bwrap +default-probe-timeout-ms+)
      (let* ((provider (make-provider :chain '(:bwrap)
                                      :probe-bwrap (lambda () t)))
             (confined (confine provider :mode :read-only :workspace-root "/tmp"
                                :argv #("bash" "-c"
                                        "touch /tmp/dsh-sandbox-local-probe"))))
        (is (eq :full (getf confined :enforcement)))
        (multiple-value-bind (output error-output code)
            (uiop:run-program (coerce (getf confined :argv) 'list)
                              :output :string :error-output :string
                              :ignore-error-status t)
          (declare (ignore output))
          (is (not (eql 0 code)))
          (is (search (aref (cdr (assoc :bwrap +denial-signatures+)) 0)
                      error-output
                      :test #'char-equal))))
      (is (typep (signalled-condition
                  (lambda () (confine (make-provider :chain '(:bwrap)))))
                 'sandbox-unavailable-error))))
