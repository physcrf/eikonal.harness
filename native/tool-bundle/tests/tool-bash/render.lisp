;;;; render.lisp --- the two model-facing renderers
;;;;
;;;; Port of the `renderResult' and `renderProcessRead' describe blocks of
;;;; `shell/tool-bash/tests/tools.spec.ts'.  The fixtures are the canonical wire
;;;; objects and the seam's own plists, which is what each renderer reads.

(in-package #:eikonal.harness.native.tool-bash/tests)

(in-suite tool-bash-suite)

(defun collected (text &key truncated spill-path)
  "One wire captured-output object (`\"text\"', `\"truncated\"', `\"spillPath\"')."
  (append (list "text" text "truncated" (and truncated t))
          (when spill-path (list "spillPath" spill-path))))

(defun wire-run (&key (exit-code 0) (signal 'null) (timed-out nil) (aborted nil)
                       (timeout-ms 1000) (stdout "") (stderr "")
                       stdout-truncated stdout-spill sandbox)
  "One canonical foreground wire object."
  (append (list "exitCode" (if (eq exit-code 'null) 'null exit-code)
                "signal" signal
                "timedOut" timed-out
                "aborted" aborted
                "timeoutMs" timeout-ms
                "stdout" (collected stdout :truncated stdout-truncated :spill-path stdout-spill)
                "stderr" (collected stderr))
          (when sandbox (list "sandbox" sandbox))))

;;; ---------------------------------------------------------------------------
;;; renderResult
;;; ---------------------------------------------------------------------------

(test render-result-renders-stderr-only-output-without-a-stdout-prefix
  (is (equal (format nil "[stderr]~%err~%")
             (render-result (wire-run :stderr (format nil "err~%"))))))

(test render-result-adds-a-separator-when-stdout-does-not-end-with-a-newline
  (is (equal (format nil "out~%[stderr]~%err")
             (render-result (wire-run :stdout "out" :stderr "err")))))

(test render-result-appends-exit-code-markers-after-a-newline-for-unterminated-output
  (is (equal (format nil "x~%[exit code: 7]")
             (render-result (wire-run :exit-code 7 :stdout "x")))))

(test render-result-renders-signal-kills-without-the-timeout-marker
  (is (equal (format nil "(no output)~%[killed by signal: SIGKILL]")
             (render-result (wire-run :exit-code 'null :signal "SIGKILL")))))

(test render-result-reports-a-timeout-that-exited-zero-without-a-kill-marker
  (is (equal (format nil "(no output)~%[timed out after 1000ms]")
             (render-result (wire-run :timed-out t)))))

(test render-result-orders-the-timeout-marker-before-a-kill-marker
  (is (equal (format nil "(no output)~%[timed out after 1000ms]~%[killed by signal: SIGTERM]")
             (render-result (wire-run :exit-code 'null :signal "SIGTERM" :timed-out t)))))

(test render-result-notes-truncation-with-a-fallback-when-the-spill-path-is-missing
  (is (equal (format nil "tail~%[output truncated; full output: (unavailable)]")
             (render-result (wire-run :stdout "tail" :stdout-truncated t)))))

(test render-result-reports-sandbox-denials-before-exit-status
  (let ((result (wire-run :exit-code 1 :stderr "denied"
                          :sandbox (list "mode" "read-only" "denied" t))))
    (is (equal (format nil "[stderr]~%denied~%[sandbox: file access denied under read-only mode]~%[exit code: 1]")
               (render-result result)))
    (is (search "[sandbox: escalation available"
                (render-result result (list :workspace-write))))
    (is (not (search "[sandbox:"
                     (render-result (wire-run :sandbox (list "mode" "read-only" "denied" nil))
                                    (list :workspace-write)))))))

;;; ---------------------------------------------------------------------------
;;; renderProcessRead
;;; ---------------------------------------------------------------------------

(defparameter +lossy-base+ (list :delta (format nil "out~%") :lossy nil)
  "One lossless background read, the `base' fixture of the upstream block.")

(test render-process-read-returns-the-delta-verbatim-for-a-lossless-read
  (is (equal (format nil "out~%") (render-process-read +lossy-base+)))
  (is (equal "" (render-process-read (list :delta "" :lossy nil)))))

(test render-process-read-appends-the-loss-notice-with-the-available-spill-paths
  (is (equal (format nil "out~%[some output was dropped from memory; full output: /spill/out.log]")
             (render-process-read (list :delta (format nil "out~%") :lossy t
                                        :stdout-spill-path "/spill/out.log"))))
  (is (equal (format nil "out~%[some output was dropped from memory; full output: /spill/out.log, /spill/err.log]")
             (render-process-read (list :delta (format nil "out~%") :lossy t
                                        :stdout-spill-path "/spill/out.log"
                                        :stderr-spill-path "/spill/err.log")))))

(test render-process-read-reports-unavailable-when-a-lossy-read-has-no-spill-path
  (is (equal (format nil "out~%[some output was dropped from memory; full output: (unavailable)]")
             (render-process-read (list :delta (format nil "out~%") :lossy t)))))

(test render-process-read-empty-lossy-delta-is-the-notice-alone
  (is (equal "[some output was dropped from memory; full output: /spill/err.log]"
             (render-process-read (list :delta "" :lossy t
                                        :stderr-spill-path "/spill/err.log")))))

(test render-process-read-inserts-the-separating-newline-only-when-the-delta-lacks-one
  (is (equal (format nil "tail~%[some output was dropped from memory; full output: (unavailable)]")
             (render-process-read (list :delta "tail" :lossy t))))
  (is (equal (format nil "tail~%[some output was dropped from memory; full output: (unavailable)]")
             (render-process-read (list :delta (format nil "tail~%") :lossy t)))))

(test render-process-read-appends-settled-sandbox-denial-and-runner-failure-facts
  (is (search "[sandbox: escalation available"
              (render-process-read +lossy-base+
                                  (list :mode :read-only :denied t)
                                  (list :workspace-write))))
  (is (equal (format nil "tail~%[sandbox: file access denied under read-only mode]")
             (render-process-read (list :delta "tail" :lossy nil)
                                  (list :mode :read-only :denied t))))
  (let ((runner (render-process-read (list :delta "" :lossy nil)
                                     (list :mode :workspace-write :denied t :runner-failed t)
                                     (list :danger-full-access))))
    (is (search "sandbox runner itself failed under workspace-write mode" runner))
    (is (not (search "file access denied" runner)))))
