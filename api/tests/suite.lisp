(in-package #:eikonal.harness.api/tests)

(def-suite api-suite
  :description "The embedding API (RH1.2; narrowed through SD1.10; HN1.1 driver/session entries).")

(in-suite api-suite)

(defun run-tests ()
  (let ((result (run 'api-suite)))
    (explain! result)
    (unless (results-status result)
      (error "api tests failed."))))

(defparameter +expected-exports+
  '("OPEN-SESSION" "RUN-TURN" "START-TURN"
    "TURN-JOB" "TURN-JOB-P" "TURN-JOB-AGENT" "TURN-JOB-THREAD"
    "TURN-JOB-DONE-P" "TURN-JOB-WAIT" "TURN-JOB-CANCEL"
    "REGISTER-TOOL" "ON-EVENT"
    "SET-APPROVAL-POLICY" "FLUSH-SESSION-STORE"
    "DEFINE-CONTEXT-PROVIDER" "CONTEXT-SECTIONS" "CONTEXT-PROMPT"
    "DEFINE-TOOL"
    "RESOLVE-CONFIG" "CONFIGURATION-OPTION" "BOOT-TREE" "DISPOSE-TREE"
    "RESUME-AGENT" "TURN-TRANSCRIPT" "DEFAULT-RECOVERY-POLICY")
  "The entry surface.  Values, service names and conditions live in the values system.")

(test api-export-surface-is-pinned
  (let ((actual '()))
    (do-external-symbols (symbol '#:eikonal.harness.api)
      (push (symbol-name symbol) actual))
    (setf actual (sort actual #'string<))
    (let ((expected (sort (copy-list +expected-exports+) #'string<)))
      (is (equal expected actual)
          (format nil "missing=~s extra=~s"
                  (set-difference expected actual :test #'string=)
                  (set-difference actual expected :test #'string=))))))

(test value-accessors-moved-out-of-the-entry-api
  (dolist (name '("CONTEXT-GET" "AGENT-SESSION" "SESSION-EVENTS" "EVENT-TYPE"
                  "+TOOL-RUNTIME-SERVICE-NAME+" "+SUBAGENTS-SERVICE-NAME+"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (declare (ignore symbol))
      (is (not (eq status :external)))
      (multiple-value-bind (value-symbol value-status)
          (find-symbol name '#:eikonal.harness.api.values)
        (is (not (null value-symbol)))
        (is (eq value-status :external))))))

(test all-expected-entries-are-exported
  (dolist (name +expected-exports+)
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (is (not (null symbol)))
      (is (eq status :external)))))

(test hn1-driver-and-session-entries-are-functions
  (dolist (name '("START-TURN" "TURN-JOB-P" "TURN-JOB-DONE-P" "TURN-JOB-WAIT"
                  "TURN-JOB-CANCEL" "RESOLVE-CONFIG" "CONFIGURATION-OPTION"
                  "BOOT-TREE" "DISPOSE-TREE"
                  "RESUME-AGENT" "TURN-TRANSCRIPT"
                  "DEFAULT-RECOVERY-POLICY"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (is (eq status :external))
      (is (and symbol (fboundp symbol))))))

(test hn1-risk-free-minimal-tree-entries-work
  (let* ((base (string-right-trim "/" (namestring (uiop:temporary-directory))))
         (root (format nil "~a/dsh-api-tests-~6,'0x" base (random 1000000)))
         (directory (uiop:ensure-directory-pathname root)))
    (ensure-directories-exist (merge-pathnames "skills/" directory))
    (unwind-protect
         (let ((config (resolve-config :minimal
                                       (list :workspace root :home root))))
           (is (not (listp config)))
           (is (equal root (configuration-option config :workspace)))
           (multiple-value-bind (ctx path)
               (boot-tree :minimal config)
             (is (not (null ctx)))
             (is (eq t (dispose-tree :minimal ctx path)))
             (is (eq t (dispose-tree :minimal ctx path))
                 "dispose-tree is idempotent")))
      (uiop:delete-directory-tree directory
                                  :validate t :if-does-not-exist :ignore))))

(test hn1-default-recovery-policy-is-an-object
  (is (not (null (default-recovery-policy)))))

(test hn1-values-and-events-are-exported-by-the-values-system
  (dolist (name '("+AGENT-LOOP-SERVICE-NAME+" "+SESSIONS-SERVICE-NAME+"
                  "USER-QUESTIONS/REQUEST" "APPROVAL/REQUEST"
                  "SESSION-ALREADY-OWNED-ERROR"
                  "COMPACTION-ENGINE-COMPACT-NOW"
                  "PROVIDER-REQUEST-FAILED" "TURN-BUDGET-EXHAUSTED"
                  "CONTINUE-TURN" "DECIDE-MODEL-REQUEST-RECOVERY"
                  "DECIDE-TURN-BUDGET-RECOVERY"
                  "MAKE-RECOVERY-DECISION-EVENT"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api.values)
      (is (eq status :external))
      (is (not (null symbol))))))

(test unknown-run-turn-keywords-are-caught-at-compile-time
  (let ((conditions '()))
    (handler-bind ((warning (lambda (condition)
                              (push condition conditions)
                              (muffle-warning)))
                   (error (lambda (condition)
                            (push condition conditions)
                            (muffle-warning))))
      (compile nil '(lambda (agent)
                      (eikonal.harness.api:run-turn agent "x" :bogus-keyword 1))))
    (is (not (null conditions))))
  (let ((conditions '()))
    (handler-bind ((warning (lambda (condition)
                              (push condition conditions)
                              (muffle-warning))))
      (compile nil '(lambda (agent)
                      (eikonal.harness.api:run-turn agent "x" :max-steps 2))))
    (is (null conditions))))

(test renamed-approval-and-flush-entries-exist
  (is (fboundp 'set-approval-policy))
  (is (fboundp 'flush-session-store))
  ;; SD1.10: eikonal migrated to the accurately named entries, so the two
  ;; misleading aliases are gone rather than kept as deprecated fallbacks.
  (dolist (name '("APPROVE" "CHECKPOINT"))
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (declare (ignore symbol))
      (is (not (eq status :external))))))
