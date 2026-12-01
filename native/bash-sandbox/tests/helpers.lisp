;;;; helpers.lisp --- the denial projection over the shared diagnostics

(in-package #:eikonal.harness.native.bash-sandbox/tests)

(in-suite bash-sandbox-suite)

(defun run-result (exit-code stderr)
  "A SHELL-RUN-RESULT plist with the two members CLASSIFY-DENIAL reads."
  (list :exit-code exit-code :signal nil :timed-out nil :aborted nil
        :timeout-ms 1000
        :stdout (list :text "" :truncated nil)
        :stderr (list :text stderr :truncated nil)))

(test classify-denial-never-classifies-a-clean-exit-or-a-signal-kill
  (is (null (classify-denial (run-result 0 "Permission denied") +unix-signatures+)))
  (is (null (classify-denial (run-result nil "Permission denied") +unix-signatures+))))

(test classify-denial-classifies-failed-runs-by-the-wraps-own-dialect-conservatively
  (is (classify-denial (run-result 1 "touch: cannot touch /x: Read-only file system")
                       +unix-signatures+))
  (is (classify-denial (run-result 1 "sh: /x: Permission denied") +unix-signatures+))
  ;; Bare EPERM is not a Linux runner's dialect: mount/kill/ptrace fail with it
  ;; unsandboxed too, and claiming a file denial here would tell the model the
  ;; sandbox blocked something it never governed.
  (is (null (classify-denial (run-result 1 "mount: Operation not permitted")
                             +unix-signatures+)))
  (is (null (classify-denial (run-result 1 "No such file or directory")
                             +unix-signatures+))))

(test classify-denial-matches-exactly-the-active-backends-dialect
  ;; The same stderr flips meaning with the backend: under Seatbelt, EPERM text IS
  ;; how the kernel refuses a governed file write; under bwrap's EROFS-only dialect,
  ;; `Permission denied' is ordinary DAC, not the sandbox.
  (is (classify-denial (run-result 1 "bash: /etc/x: Operation not permitted")
                       #("operation not permitted")))
  (is (null (classify-denial (run-result 1 "sh: /x: Permission denied")
                             #("read-only file system")))))
