;;;; command-compact.lisp --- the command's cases
;;;;
;;;; Port of `command-compact/tests/command-compact.spec.ts'.  The registration,
;;;; the accounting, the failure mapping, and the two preservation cases are
;;;; ported one for one; the adaptations are stated once here rather than
;;;; repeated:
;;;;
;;;;   * the original's `drains an aborted handler through close and flush before
;;;;     plugin disposal settles' drives promises the command's own effect keeps in
;;;;     an `active' set.  A Common Lisp handler is synchronous, so there is
;;;;     nothing in flight when the plugin is disposed and the case has no
;;;;     counterpart; the disposal half it also asserts is covered by the
;;;;     registration case below.
;;;;   * `loader-composition.spec.ts' drives the whole cordis Loader over a written
;;;;     YAML config and an injected module map.  That machinery belongs to
;;;;     `cordis-loader', which this checkout tests at its own level, and the same
;;;;     assembled command plane is what the fixture here mounts; the file header
;;;;     of the `.asd' records the same reading.
;;;;   * the `it.each' failure table is written out here rather than read from the
;;;;     implementation's own table, so a drifted text is a failure and not a
;;;;     tautology.

(in-package #:eikonal.harness.compaction.command-compact/tests)

(in-suite command-compact-suite)

;;; ---------------------------------------------------------------------------
;;; The expected failure texts, as the original's table states them
;;; ---------------------------------------------------------------------------

(defparameter +expected-failure-texts+
  '((:busy . "Compaction is unavailable because this process has an active compaction, or the agent is not idle.")
    (:cancelled . "Compaction cancelled.")
    (:changed . "The history selected for compaction changed before it could be replaced. The attempt is recorded in the session log.")
    (:summary . "Compaction could not produce a useful summary. The attempt is recorded in the session log.")
    (:commit . "Compaction did not finish cleanly; some session history may have changed. Inspect the current session state before retrying.")
    (:persistence . "Compaction finished, but the session could not be saved."))
  "The six expected failure classes and the exact human text each maps to.")

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-one-argument-free-command-with-safe-exports-and-disposes-it
  (let* ((test (harness))
         (runtime (runtime-of (getf test :ctx)))
         (agent (getf test :agent)))
    (is (eq 'command-compact +command-compact-name+))
    (is (equal (list +commands-service-name+ +compaction-service-name+)
               +command-compact-inject+))
    (let ((descriptor (find "compact" (command-runtime-list runtime agent)
                            :key (lambda (one) (json-object-field one "name"))
                            :test #'equal)))
      (is (not (null descriptor)))
      (is (equal "@deepseek-ai/dsh-command-compact"
                 (json-object-field descriptor "definitionId")))
      (is (equal "Compact older conversation history"
                 (json-object-field descriptor "description"))))
    (fiber-dispose (getf test :plugin))
    (is (null (command-runtime-find runtime agent "compact")))))

;;; ---------------------------------------------------------------------------
;;; The command
;;; ---------------------------------------------------------------------------

(test reports-success-with-useful-accounting-and-forwards-the-exact-target-and-signal
  (let* ((test (harness))
         (signal (make-abort-signal))
         (execution (execute test "" signal))
         (result (getf execution :result)))
    (is (deep-equal-json
         (list :kind :success
               :text "Compacted 3 history items (~42 tokens)."
               :source-event-seq 2)
         result))
    (is (equal (getf execution :command-id)
               (expect-last-lifecycle test "" result)))
    (is (= 1 (length (stub-calls (getf test :compact)))))
    (let ((call (first (stub-calls (getf test :compact)))))
      (is (eq (getf test :agent) (getf call :agent)))
      (is (eq signal (getf call :signal))))))

(test returns-direct-no-history-and-argument-rejection-results
  (let* ((test (harness :result nil))
         (empty-execution (execute test))
         (empty (getf empty-execution :result)))
    (is (deep-equal-json (list :kind :success :text "No compactable history yet.")
                         empty))
    (is (equal (getf empty-execution :command-id)
               (expect-last-lifecycle test "" empty)))
    (let* ((rejected-execution (execute test " now"))
           (rejected (getf rejected-execution :result)))
      (is (deep-equal-json (list :kind :error :text +compact-usage+) rejected))
      (is (equal (getf rejected-execution :command-id)
                 (expect-last-lifecycle test " now" rejected))))
    ;; The rejected request never reached the engine.
    (is (= 1 (length (stub-calls (getf test :compact)))))))

(test maps-expected-failures-to-direct-errors
  (dolist (entry +expected-failure-texts+)
    (let* ((test (harness :failure (make-condition 'manual-compaction-error
                                                   :code (car entry)
                                                   :message "backend detail")))
           (execution (execute test))
           (result (getf execution :result)))
      (is (deep-equal-json (list :kind :error :text (cdr entry)) result))
      (is (equal (getf execution :command-id)
                 (expect-last-lifecycle test "" result))))))

(test preserves-cancellation-and-unexpected-implementation-failures
  ;; A cancellation raised during the backend call wins over the backend's own
  ;; classification, and the abort reason is what the caller sees.
  (let* ((test (harness))
         (signal (make-abort-signal))
         (abort (make-condition 'simple-error :format-control "operator cancelled")))
    (setf (stub-operation (getf test :compact))
          (lambda ()
            (abort-signal-abort signal abort)
            (error (make-condition 'manual-compaction-error
                                   :code :summary :message "late failure"))))
    (is (eq abort (signalled-condition (lambda () (execute test "" signal)))))
    (expect-last-lifecycle test "" (list :kind :error :text "operator cancelled")))
  ;; An unexpected implementation failure is re-signalled untouched.
  (let* ((test (harness))
         (bug (make-condition 'simple-error :format-control "unexpected backend bug")))
    (setf (stub-failure (getf test :compact)) bug)
    (is (eq bug (signalled-condition (lambda () (execute test)))))
    (expect-last-lifecycle test "" (list :kind :error :text "unexpected backend bug"))))
