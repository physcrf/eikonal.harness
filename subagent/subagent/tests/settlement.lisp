;;;; settlement.lisp --- run settlement and the out-of-process vocabulary
;;;;
;;;; Port of `packages/subagent/subagent/tests/run-settlement.spec.ts' and
;;;; `packages/subagent/subagent/tests/out-of-process.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A failure detail has no `Error: ' prefix
;;;;     `String(new Error(\"transport gone\"))' is the sentence with that prefix,
;;;;     which is a JavaScript artifact; PRINC-TO-STRING of a condition writes its
;;;;     report, so the ported expectation is the same sentence without it.
;;;;   A promise is a completion
;;;;     `attempt' is a JOB-COMPLETION that settles with the terminal result, so a
;;;;     case that means to fail builds one and fails it before handing it over.
;;;;   `NO_START_CAPABILITIES' is one shared plist
;;;;     `Object.isFrozen' has no counterpart and is not asserted; what the case
;;;;     pins is that the advertisement declares all five flags false.
;;;;   The relative-cwd case is not ported
;;;;     `path.relative(process.cwd(), tmp)' followed by a lexical resolve is
;;;;     covered by EIKONAL.HARNESS.UTIL.HOME-PATHS's own NORMALIZE-PATH cases; this file keeps
;;;;     the empty-override refusal and the absolute pass-through, which are the
;;;;     two branches `validateConfiguredCwd' adds on top of it.
;;;;   A permission probe needs a real directory
;;;;     The no-search-permission case chmods a real directory and asks for it
;;;;     back; it is ported unchanged, with the mode restored in the case's own
;;;;     UNWIND-PROTECT.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun text-result (&rest overrides)
  "A SubagentResult plist for a completed run carrying one text block."
  (let ((result (make-subagent-result :output (vector (list :type :text :text "partial"))
                                      :stop-reason :completed)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun settled (value)
  "A completion already settled with VALUE."
  (let ((completion (make-job-completion)))
    (job-completion-settle completion value)
    completion))

(defun failed (condition)
  "A completion already rejected with CONDITION."
  (let ((completion (make-job-completion)))
    (job-completion-fail completion condition)
    completion))

(defun stub-run (&key (id "child") result (dispose (lambda () nil)) local-agent)
  "One published run handle over a settled RESULT and a DISPOSE of choice."
  (make-subagent-run :run-id id
                     :local-agent local-agent
                     :result (settled result)
                     :dispose dispose))

(defun make-temp-directory (prefix)
  "Create and answer a fresh directory under the system temporary directory."
  (let ((path (format nil "~a~a-~a/"
                      (namestring (uiop:temporary-directory))
                      prefix
                      (subseq (random-uuid) 0 8))))
    (ensure-directories-exist path)
    path))

;;; ---------------------------------------------------------------------------
;;; Outcome mapping
;;; ---------------------------------------------------------------------------

(test settle-run-maps-the-stop-reason-onto-its-task-outcome
  (dolist (case (list (list :completed (list :status :completed :output "partial"))
                      (list :aborted (list :status :killed))
                      (list :error (list :status :failed :detail "error"))
                      (list :max-tokens (list :status :failed :detail "max-tokens"))
                      (list :refusal (list :status :failed :detail "refusal"))
                      (list :paused (list :status :failed :detail "paused"))))
    (destructuring-bind (stop-reason expected) case
      (is (equalp expected
                  (settle-run (stub-run :result (text-result :stop-reason stop-reason))))))))

(test settle-run-disposes-the-run-before-reporting-on-both-result-paths
  (let ((order '()))
    (let ((completed (settle-run
                      (stub-run :id "child-1"
                                :result (text-result :output (vector (list :type :text
                                                                           :text "ok")))
                                :dispose (lambda () (push :dispose order) nil)))))
      (push :reported order)
      (is (equal (list :status :completed :output "ok") completed))
      (is (equal '(:dispose :reported) (nreverse order))))
    ;; An infrastructure rejection still disposes and reports failed.
    (let ((disposed nil))
      (let ((outcome (settle-run
                      (make-subagent-run
                       :run-id "child-2" :local-agent nil
                       :result (failed (make-condition 'simple-error
                                                       :format-control "transport gone"))
                       :dispose (lambda () (setf disposed t) nil)))))
        (is (equal (list :status :failed :detail "transport gone") outcome)))
      (is (eq t disposed)))
    (let ((dispose-failed
            (settle-run
             (stub-run :id "child-4"
                       :result (text-result :output (vector))
                       :dispose (lambda ()
                                  (error (make-condition
                                          'simple-error
                                          :format-control "reap failed")))))))
      (is (equal (list :status :failed :detail "dispose failed: reap failed")
                 dispose-failed)))
    (let ((both-failed
            (settle-run
             (make-subagent-run
              :run-id "child-5" :local-agent nil
              :result (failed (make-condition 'simple-error :format-control "result failed"))
              :dispose (lambda ()
                         (error (make-condition 'simple-error
                                                :format-control "reap failed")))))))
      (is (equal (list :status :failed
                       :detail "result failed; dispose failed: reap failed")
                 both-failed)))))

(test keeps-provider-diagnostics-separate-in-failed-background-outcomes
  (is (equal (list :status :failed
                   :detail "error; diagnostic: Claude Code denied a tool request")
             (settle-run (stub-run
                          :id "child-diagnostic"
                          :result (make-subagent-result
                                   :output (vector (list :type :text
                                                         :text "partial assistant text"))
                                   :stop-reason :error
                                   :diagnostic "Claude Code denied a tool request"
                                   :diagnostic-p t))))))

(test treats-a-diagnostic-bearing-remote-abort-as-failed
  (is (equal (list :status :failed :detail "aborted; diagnostic: ACP permission was denied")
             (settle-run (stub-run
                          :id "child-remote-abort"
                          :result (make-subagent-result
                                   :output (vector)
                                   :stop-reason :aborted
                                   :diagnostic "ACP permission was denied"
                                   :diagnostic-p t))))))

;;; ---------------------------------------------------------------------------
;;; Diagnostics
;;; ---------------------------------------------------------------------------

(defparameter +truncation-suffix+ "[diagnostic truncated]"
  "The visible marker the port appends to a shortened diagnostic.

The source's own constant carries a leading newline; only the marker is asserted
here, which is what the original's spec matches too.")

(defun truncation-suffix-p (text)
  "Whether TEXT ends with the truncation marker."
  (and (>= (length text) (length +truncation-suffix+))
       (string= +truncation-suffix+ text
                :start2 (- (length text) (length +truncation-suffix+)))))

(defun utf8-length (text)
  "TEXT's size in UTF-8 octets."
  (length (sb-ext:string-to-octets text :external-format :utf-8)))

(test bounds-multibyte-diagnostics-and-marks-truncation
  (let* ((exact (make-string +max-subagent-diagnostic-bytes+ :initial-element #\x))
         (oversized (with-output-to-string (stream)
                      (dotimes (index +max-subagent-diagnostic-bytes+)
                        (declare (ignore index))
                        (write-string "权限" stream))))
         (parts (list :attempt (failed (make-condition 'simple-error
                                                       :format-control "provider failed"))
                      :collect-output (lambda () (vector))
                      :collect-diagnostic (lambda () exact)
                      :cancelled (lambda () nil)
                      :on-abort (lambda () nil))))
    (is (equal exact (subagent-result-diagnostic (job-completion-await
                                                  (settle-run-result parts)))))
    (let* ((outcome (job-completion-await
                     (settle-run-result
                      (list* :collect-diagnostic (lambda () oversized) parts))))
           (limited (subagent-result-diagnostic outcome)))
      (is (<= (utf8-length limited) +max-subagent-diagnostic-bytes+))
      (is (truncation-suffix-p limited))
      ;; A truncated multi-byte piece never leaves a replacement character.
      (is (not (find #\Replacement_Character limited)))
      (is (eq :error (subagent-result-stop-reason outcome))))))

(test applies-the-same-diagnostic-rules-to-provider-returned-results
  (let ((oversized (with-output-to-string (stream)
                     (dotimes (index +max-subagent-diagnostic-bytes+)
                       (declare (ignore index))
                       (write-string "权限" stream)))))
    (let* ((outcome (job-completion-await
                     (settle-run-result
                      (list :attempt (settled (make-subagent-result
                                               :output (vector)
                                               :stop-reason :error
                                               :diagnostic oversized
                                               :diagnostic-p t))
                            :collect-output (lambda () (vector))
                            :cancelled (lambda () nil)
                            :on-abort (lambda () nil)))))
           (limited (subagent-result-diagnostic outcome)))
      (is (<= (utf8-length limited) +max-subagent-diagnostic-bytes+))
      (is (truncation-suffix-p limited)))
  ;; A provider failure without a diagnostic passes through unchanged.
  (is (equalp (list :output (vector) :stop-reason :error)
              (job-completion-await
               (settle-run-result
                (list :attempt (settled (make-subagent-result :output (vector)
                                                              :stop-reason :error))
                      :collect-output (lambda () (vector))
                      :cancelled (lambda () nil)
                      :on-abort (lambda () nil))))))
  ;; Cancellation that settled locally after the attempt wins.
  (is (equalp (list :output (vector (list :type :text :text "partial"))
                    :stop-reason :aborted)
              (job-completion-await
               (settle-run-result
                (list :attempt (settled (make-subagent-result :output (vector)
                                                              :stop-reason :completed))
                      :collect-output (lambda ()
                                        (vector (list :type :text :text "partial")))
                      :cancelled (lambda () t)
                      :on-abort (lambda () nil))))))))

;;; ---------------------------------------------------------------------------
;;; The out-of-process vocabulary
;;; ---------------------------------------------------------------------------

(test the-no-capabilities-advertisement-declares-every-flag-false
  (is (equal (list :agent-options nil :output-schema nil :depth-limit nil
                   :tool-filter nil :persona nil :agent-preset nil)
             no-start-capabilities)))

(test accepts-positive-finite-bounds-and-rejects-zero-negatives-and-nan
  (is (eq 1 (assert-positive-finite "p" "graceMs" 1)))
  (is (eq t (signalled-with "p: graceMs must be a positive finite number"
                            (lambda () (assert-positive-finite "p" "graceMs" 0)))))
  (is (eq t (signalled-with "positive finite"
                            (lambda () (assert-positive-finite "p" "graceMs" -5)))))
  (is (eq t (signalled-with "positive finite"
                            (lambda () (assert-positive-finite
                                        "p" "graceMs"
                                        ;; The one NaN this port can name: a quiet
                                        ;; double NaN, whose two halves are the
                                        ;; conventional exponent and payload.
                                        (sb-kernel:make-double-float #x7ff80000 0))))))
  (is (eq t (signalled-with "positive finite"
                            (lambda () (assert-positive-finite
                                        "p" "graceMs"
                                        sb-ext:double-float-positive-infinity))))))

(test accepts-an-absolute-enterable-directory-and-rejects-relative-or-missing-paths
  (let ((tmp (namestring (uiop:temporary-directory))))
    (is (string= tmp (assert-usable-cwd "p" "config cwd" tmp)))
    (is (eq t (signalled-with "must be an absolute path"
                              (lambda () (assert-usable-cwd "p" "config cwd" "relative/path")))))
    (is (eq t (signalled-with "not an accessible directory"
                              (lambda ()
                                (assert-usable-cwd "p" "config cwd"
                                                   (format nil "~adsh-no-such-dir-xyz" tmp))))))))

(test rejects-an-existing-path-that-is-a-file-not-a-directory
  (let ((directory (make-temp-directory "oop-file-")))
    (unwind-protect
         (let ((file (format nil "~aplain.txt" directory)))
           (with-open-file (stream file :direction :output :if-exists :supersede)
             (write-string "not a dir" stream))
           (is (eq t (signalled-with "not an accessible directory"
                                     (lambda () (assert-usable-cwd "p" "config cwd" file))))))
      (uiop:delete-directory-tree (pathname directory) :validate t :if-does-not-exist :ignore))))

(test rejects-a-directory-without-search-permission
  ;; statSync().isDirectory() is true for a mode-600 directory, but a subprocess
  ;; cwd needs SEARCH permission — the spawn would fail EACCES.
  (let ((directory (make-temp-directory "oop-noexec-")))
    (unwind-protect
         (progn
           (sb-posix:chmod directory #o600)
           (is (eq t (signalled-with "not an accessible directory"
                                     (lambda () (assert-usable-cwd "p" "config cwd" directory))))))
      (sb-posix:chmod directory #o700)
      (uiop:delete-directory-tree (pathname directory) :validate t :if-does-not-exist :ignore))))

(test validate-configured-cwd-passes-absent-through-fails-empty-and-normalizes-absolute
  (is (null (validate-configured-cwd "p" nil)))
  (is (eq t (signalled-with "config cwd must not be empty"
                            (lambda () (validate-configured-cwd "p" "")))))
  (let ((tmp (namestring (uiop:temporary-directory))))
    (is (string= (normalize-path tmp) (validate-configured-cwd "p" tmp)))))

(test resolve-child-cwd-prefers-the-override-then-validates-the-parent-session-cwd
  (let ((tmp (namestring (uiop:temporary-directory))))
    (is (string= tmp (resolve-child-cwd "p" tmp nil)))
    (is (string= tmp (resolve-child-cwd "p" nil tmp)))
    (is (eq t (signalled-with "no working directory for the child"
                              (lambda () (resolve-child-cwd "p" nil nil)))))
    (is (eq t (signalled-with "parent session cwd must be an absolute path"
                              (lambda () (resolve-child-cwd "p" nil "relative/parent")))))))

;;; ---------------------------------------------------------------------------
;;; settleRunResult
;;; ---------------------------------------------------------------------------

(test passes-a-successful-attempt-through-and-removes-the-abort-listener
  (let ((unsubscribed 0))
    (let ((result (job-completion-await
                   (settle-run-result
                    (list :attempt (settled (make-subagent-result
                                             :output (vector (list :type :text :text "done"))
                                             :stop-reason :completed))
                          :collect-output (lambda () (vector))
                          :cancelled (lambda () nil)
                          :on-abort (lambda () (incf unsubscribed)))))))
      (is (eq :completed (subagent-result-stop-reason result)))
      ;; The listener was removed at settlement, so a later abort cannot reach it.
      (is (= 1 unsubscribed)))))

(test reads-an-in-flight-rejection-as-aborted-when-cancellation-already-settled
  (is (equalp (list :output (vector (list :type :text :text "partial"))
                    :stop-reason :aborted)
              (job-completion-await
               (settle-run-result
                (list :attempt (failed (make-condition 'simple-error
                                                      :format-control "pipe torn mid-cancel"))
                      :collect-output (lambda ()
                                        (vector (list :type :text :text "partial")))
                      :cancelled (lambda () t)
                      :on-abort (lambda () nil)))))))

(test flattens-a-failure-through-a-contained-on-error-sink
  (let ((seen '()))
    (let ((result (job-completion-await
                   (settle-run-result
                    (list :attempt (failed (make-condition 'simple-error
                                                           :format-control "transport died"))
                          :collect-output (lambda () (vector))
                          :cancelled (lambda () nil)
                          :on-error (lambda (error stop-reason)
                                      (push (format nil "~(~a~):~a" stop-reason
                                                    (princ-to-string error))
                                            seen)
                                      (error "sink failure must be contained"))
                          :on-abort (lambda () nil))))))
      (is (eq :error (subagent-result-stop-reason result)))
      (is (equal '("error:transport died") (nreverse seen))))))

(test flattens-a-failure-without-a-sink
  (is (eq :error
          (subagent-result-stop-reason
           (job-completion-await
            (settle-run-result
             (list :attempt (failed (make-condition 'simple-error
                                                    :format-control "no sink configured"))
                   :collect-output (lambda () (vector))
                   :cancelled (lambda () nil)
                   :on-abort (lambda () nil))))))))

;;; ---------------------------------------------------------------------------
;;; subprocessRunHandle
;;; ---------------------------------------------------------------------------

(test publishes-an-idempotent-dispose-that-cancels-locally-and-awaits-teardown
  (let ((unsubscribed 0) (cancels 0) (teardowns 0))
    (let ((run (subprocess-run-handle
                (list :id "run-1"
                      :result (settled (make-subagent-result :output (vector)
                                                             :stop-reason :completed))
                      :on-abort (lambda () (incf unsubscribed))
                      :request-cancel (lambda () (incf cancels))
                      :teardown (lambda () (incf teardowns) :reaped)))))
      (is (null (subagent-run-local-agent run)))
      (is (equal "run-1" (subagent-run-run-id run)))
      (let ((disposal (funcall (subagent-run-dispose run))))
        ;; Idempotent: a second disposal answers the first one's answer.
        (is (eq disposal (funcall (subagent-run-dispose run))))
        (is (eq :reaped disposal))
        (is (= 1 unsubscribed))
        (is (= 1 cancels))
        (is (= 1 teardowns))))))
