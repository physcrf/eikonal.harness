;;;; runner.lisp --- executing a configured command hook
;;;;
;;;; Port of `runner.ts': build the resolved request from the hook's command,
;;;; timeout, stdin payload, and the bridge's environment, run it through the shell
;;;; executor, and decode the captured outcome.
;;;;
;;;; Differences from the original:
;;;;   The executor is this port's shell service
;;;;     `SHELL-RESOLVE' applies the executor's defaults and caps; `SHELL-RUN' runs
;;;;     the foreground command and answers the outcome.
;;;;   Infrastructure failure is an outcome, not a signal
;;;;     A hook that cannot run answers no exit code and the failure on stderr, so
;;;;     the calling turn proceeds; the original catches the same way.
;;;;   The clock is passed in
;;;;     `NOW' is a millisecond clock the caller supplies, as the original's
;;;;     parameter is.

(in-package #:eikonal.harness.experimental.hook-protocol)

(defparameter +default-hook-timeout-ms+ 600000
  "The reference default per-hook timeout: ten minutes, in milliseconds.")

(defstruct (run-hook-result (:constructor make-run-hook-result (&key output duration-ms)))
  "One hook run's decoded OUTPUT plus its wall-clock DURATION-MS."
  (output nil)
  (duration-ms 0))

(defun %hook-stdin (payload trailing-newline)
  "PAYLOAD as the hook's stdin text, newline-terminated when TRAILING-NEWLINE."
  (let ((text (if (stringp payload)
                  payload
                  (eikonal.harness.util.json:json-stringify payload))))
    (if trailing-newline
        (concatenate 'string text (string #\Newline))
        text)))

(defun run-hook (executor hook options now)
  "Run HOOK through EXECUTOR and decode its outcome.

HOOK is a COMMAND-HOOK; OPTIONS is a plist of `:payload', optional `:env' and
`:cwd', `:signal', `:trailing-newline', `:default-timeout-ms', and optional
`:expected-event-name'.  NOW is a millisecond clock.  A hook that cannot run is a
non-blocking error rather than a signal."
  (let* ((started (funcall now))
         (timeout-ms (if (command-hook-timeout-sec hook)
                         (* 1000 (command-hook-timeout-sec hook))
                         (getf options :default-timeout-ms)))
         (request (list :command (command-hook-command hook)
                        :timeout-ms timeout-ms
                        :stdin (%hook-stdin (getf options :payload)
                                            (getf options :trailing-newline))
                        :signal (getf options :signal)))
         (request (if (getf options :cwd)
                      (append request (list :workdir (getf options :cwd)))
                      request))
         (request (if (getf options :env)
                      (append request (list :env (getf options :env)))
                      request)))
    (handler-case
        (let* ((spec (shell-resolve executor request))
               (result (shell-run executor spec))
               ;; A signal death carries no exit code; the protocol's contract is
               ;; numeric, so it becomes a non-blocking error.
               (exit-code (shell-run-result-exit-code result)))
          (make-run-hook-result
           :output (parse-hook-output exit-code
                                      (or (shell-run-result-stdout result) "")
                                      (or (shell-run-result-stderr result) "")
                                      (getf options :expected-event-name))
           :duration-ms (- (funcall now) started)))
      (error (condition)
        (let ((message (princ-to-string condition)))
          (make-run-hook-result
           :output (parse-hook-output nil "" message (getf options :expected-event-name))
           :duration-ms (- (funcall now) started)))))))
