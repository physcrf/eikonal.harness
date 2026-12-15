(in-package #:eikonal.harness.api/tests)

(def-suite api-suite
  :description "The ten-entry embedding API (RH1.2; narrowed through SD1.10).")

(in-suite api-suite)

(defun run-tests ()
  (let ((result (run 'api-suite)))
    (explain! result)
    (unless (results-status result)
      (error "api tests failed."))))

(defparameter +expected-exports+
  '("OPEN-SESSION" "RUN-TURN" "REGISTER-TOOL" "ON-EVENT"
    "SET-APPROVAL-POLICY" "FLUSH-SESSION-STORE"
    "DEFINE-CONTEXT-PROVIDER" "CONTEXT-SECTIONS" "CONTEXT-PROMPT"
    "DEFINE-TOOL")
  "The ten entries.  Everything else a host reads lives in the values system.")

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

(test all-ten-entries-are-exported
  (dolist (name +expected-exports+)
    (multiple-value-bind (symbol status)
        (find-symbol name '#:eikonal.harness.api)
      (is (not (null symbol)))
      (is (eq status :external)))))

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

