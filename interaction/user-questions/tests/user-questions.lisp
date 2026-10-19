;;;; user-questions.lisp --- validation and the scoped answerer waterfall
;;;;
;;;; Port of tests/user-questions.spec.ts, with the differences below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The two `restores a transported …' cases become pass-through cases
;;;;     `restoreUserQuestionError' exists to re-wrap an error-like object that
;;;;     crossed a serialization boundary.  A Common Lisp provider refuses with a
;;;;     condition object, which keeps its class across the dispatch, so there is
;;;;     nothing to restore: a `user-question-error' the provider raised is
;;;;     re-signalled unchanged.  `passes-a-providers-user-question-error-
;;;;     through-unchanged' pins that, and the duplicate second spec case is
;;;;     dropped rather than repeated.
;;;;
;;;;   The `preserves %s from the provider' table becomes one case
;;;;     Its three rows (an ordinary Error, a namesake without a string code, a
;;;;     non-Error object) all reduce, without a wire boundary, to "a value that
;;;;     is not a `user-question-error' is re-signalled as it was".  The port
;;;;     states that once, with a condition, since a non-condition cannot be
;;;;     `error'-ed.
;;;;
;;;;   The stubs are real agents
;;;;     See suite.lisp: `ctx.agents.enter(root, parent)' is the registry's
;;;;     AGENT-REGISTRY-ENTER, and the stub's delegation depth becomes ownership.
;;;;
;;;;   Codes and structured values compare by content, not identity
;;;;     The original compares a code string with `toMatchObject' and a shape with
;;;;     `toEqual'.  Here CODE-IS compares the code string with EQUAL and SAME
;;;;     compares a shape with EIKONAL.HARNESS.UTIL.VALUES' DEEP-EQUAL-JSON, since `eq' keeps
;;;;     two spellings of one string apart and `equal' keeps two vectors apart.

(in-package #:eikonal.harness.interaction.user-questions/tests)

(in-suite user-questions-suite)

;;; ---------------------------------------------------------------------------
;;; Delegation and disposal
;;; ---------------------------------------------------------------------------

(test delegates-ask-requests-to-the-registered-provider
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-provider "yes")
      (register-answerer ctx answerer)
      (let* ((questions (vector (list :id "confirm" :question "Proceed?"
                                      :options (vector (list :label "yes")))))
             (result (ask ctx (list :questions questions))))
        (is (same (list :answers (vector (list :id "confirm" :selected (vector "yes"))))
                  result))
        (is (eql 1 (length (funcall seen))))
        (is (same (list :questions questions) (first (funcall seen))))))))

(test rejects-ask-requests-when-no-provider-is-registered
  (let ((ctx (mounted)))
    (is (code-is "NO_PROVIDER" (lambda () (ask ctx (questions-request)))))))

(test registers-providers-with-hmr-safe-disposal
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-provider)
      (declare (ignore seen))
      (let ((dispose (register-answerer ctx answerer)))
        (funcall dispose)
        (funcall dispose)
        (is (code-is "NO_PROVIDER" (lambda () (ask ctx (questions-request)))))))))

(test delegates-through-composed-answerers
  (let* ((ctx (mounted))
         (delegated 0))
    (context-on ctx 'user-questions/request
                (lambda (request next)
                  (declare (ignore request))
                  (incf delegated)
                  (funcall next)))
    (multiple-value-bind (answerer seen) (make-provider "second")
      (declare (ignore seen))
      (register-answerer ctx answerer))
    (is (same (list :answers (vector (list :id "confirm" :selected (vector "second"))))
              (ask ctx (list :questions
                             (vector (list :id "confirm" :question "Proceed?"
                                           :options (vector (list :label "second"))))))))
    (is (eql 1 delegated))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(test fails-before-reaching-the-provider-when-the-signal-is-already-aborted
  (let ((ctx (mounted))
        (signal (make-abort-signal))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers (vector (list :id "confirm"
                                                          :selected (vector "too late"))))))
    (abort-signal-abort signal)
    (is (code-is "ASK_ABORTED" (lambda () (ask ctx (questions-request :signal signal)))))
    (is (not asked))))

(test normalizes-an-in-flight-signal-cancellation-to-ask-aborted
  (let* ((ctx (mounted))
         (signal (make-abort-signal))
         (rejection (make-condition 'simple-error :format-control "aborted mid-flight")))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (abort-signal-abort signal rejection)
                             (error rejection)))
    (let ((failure (signalled-condition (lambda () (ask ctx (questions-request :signal signal))))))
      (is (typep failure 'user-question-error))
      (is (equal "ASK_ABORTED" (user-question-error-code failure)))
      (is (eq rejection (harness-error-cause failure))))))

(test preserves-a-domain-rejection-when-its-provider-also-aborts-the-signal
  (let* ((ctx (mounted))
         (signal (make-abort-signal))
         (cancelled (make-condition 'user-question-error
                                    :code "ASK_CANCELLED"
                                    :message "the user cancelled ask_user_question")))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (abort-signal-abort signal)
                             (error cancelled)))
    (is (eq cancelled
            (signalled-condition (lambda () (ask ctx (questions-request :signal signal))))))))

;;; ---------------------------------------------------------------------------
;;; What a provider refuses with
;;; ---------------------------------------------------------------------------

(test passes-a-providers-user-question-error-through-unchanged
  (let* ((ctx (mounted))
         (cancelled (make-condition 'user-question-error
                                    :code "ASK_CANCELLED"
                                    :message "the user cancelled ask_user_question")))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (error cancelled)))
    (let ((failure (signalled-condition (lambda () (ask ctx (questions-request))))))
      (is (typep failure 'user-question-error))
      (is (eq cancelled failure))
      (is (equal "ASK_CANCELLED" (user-question-error-code failure))))))

(test preserves-a-provider-rejection-outside-the-taxonomy
  (let* ((ctx (mounted))
         (failure (make-condition 'simple-error :format-control "provider failed")))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (error failure)))
    (is (eq failure (signalled-condition (lambda () (ask ctx (questions-request))))))))

;;; ---------------------------------------------------------------------------
;;; Empty batches
;;; ---------------------------------------------------------------------------

(test rejects-empty-question-batches-before-reaching-the-provider
  (let ((ctx (mounted))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers #())))
    (is (code-is "EMPTY_QUESTIONS" (lambda () (ask ctx (list :questions #())))))
    (is (not asked))))

;;; ---------------------------------------------------------------------------
;;; The live-caller boundary
;;; ---------------------------------------------------------------------------

(test rejects-a-live-runtime-owned-agent-before-reaching-the-provider
  (let ((ctx (mounted-with-registry))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers #())))
    (let* ((registry (registry-of ctx))
           (root (stub-agent "root"))
           (child (stub-agent "child")))
      (agent-registry-enter registry root nil)
      (agent-registry-enter registry child root)
      (let ((failure (signalled-condition
                      (lambda () (ask ctx (questions-request :agent child))))))
        (is (typep failure 'user-question-error))
        (is (equal "DELEGATED_CALLER" (user-question-error-code failure)))
        (is (equal (concatenate
                    'string
                    "human interaction is unavailable while the calling agent is owned by another live agent; "
                    "include the unresolved question or decision in the child agent's final result")
                   (harness-error-message failure)))
        (is (not asked))))))

(test reaches-the-provider-for-a-lineage-bearing-session-resumed-as-a-runtime-root
  (let ((ctx (mounted-with-registry)))
    (multiple-value-bind (answerer seen) (make-provider "yes")
      (declare (ignore seen))
      (register-answerer ctx answerer))
    (let* ((registry (registry-of ctx))
           (agent (stub-agent "resumed-root")))
      (agent-registry-enter registry agent nil)
      (is (same (list :answers (vector (list :id "confirm" :selected (vector "yes"))))
                (ask ctx (list :questions
                               (vector (list :id "confirm" :question "Proceed?"
                                             :options (vector (list :label "yes"))))
                               :agent agent)))))))

(test rejects-a-supplied-agent-when-no-live-registry-can-attest-it
  (let ((ctx (mounted))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers #())))
    (is (code-is "CALLER_NOT_LIVE"
                 (lambda () (ask ctx (questions-request :agent (stub-agent "unattested"))))))
    (is (not asked))))

(test rejects-a-stale-agent-object-that-reuses-a-live-id
  (let ((ctx (mounted-with-registry))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers #())))
    (let ((registry (registry-of ctx)))
      (agent-registry-enter registry (stub-agent "same-id") nil)
      (is (code-is "CALLER_NOT_LIVE"
                   (lambda () (ask ctx (questions-request :agent (stub-agent "same-id"))))))
      (is (not asked)))))

;;; ---------------------------------------------------------------------------
;;; Presentation intents
;;; ---------------------------------------------------------------------------

(test rejects-an-intent-whose-approve-label-names-none-of-its-own-options
  (let ((ctx (mounted))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers #())))
    ;; A wrong label among offered options, and no options offered at all.
    (dolist (options (list (vector (list :label "Approve")) nil))
      (let ((question (list :id "plan-review" :question "Approve?" :detail "# Plan"
                            :intent (list :kind :plan-review :approve "Ship it"))))
        (when options (setf (getf question :options) options))
        (is (code-is "BAD_INTENT"
                     (lambda () (ask ctx (list :questions (vector question))))))))
    (is (not asked))))

(test rejects-a-plan-review-intent-on-a-question-carrying-no-plan-to-review
  (let ((ctx (mounted))
        (asked nil))
    (register-answerer ctx (lambda (request)
                             (declare (ignore request))
                             (setf asked t)
                             (list :answers #())))
    ;; Detail IS the plan for this intent, so a UI honouring it would ask the
    ;; user to approve something they cannot see.
    (is (code-is
         "BAD_INTENT"
         (lambda ()
           (ask ctx (list :questions
                          (vector (list :id "plan-review" :question "Approve?"
                                        :options (vector (list :label "Approve")
                                                         (list :label "Keep planning"))
                                        :intent (list :kind :plan-review
                                                      :approve "Approve"))))))))
    (is (not asked))))

(test passes-an-intent-through-once-its-approve-label-names-an-offered-option
  (let ((ctx (mounted)))
    (multiple-value-bind (answerer seen) (make-provider "Approve")
      (register-answerer ctx answerer)
      (let* ((intent (list :kind :plan-review :approve "Approve"))
             (questions (vector (list :id "plain" :question "Proceed?"
                                      :options (vector (list :label "Approve")))
                                (list :id "plan-review" :question "Approve?"
                                      :detail "# Plan"
                                      :options (vector (list :label "Approve")
                                                       (list :label "Keep planning"))
                                      :intent intent)))
             (result (ask ctx (list :questions questions))))
        (is (same (vector (list :id "plain" :selected (vector "Approve"))
                          (list :id "plan-review" :selected (vector "Approve")))
                  (getf result :answers)))
        (is (same intent
                  (getf (aref (getf (first (funcall seen)) :questions) 1) :intent)))))))
;;; ---------------------------------------------------------------------------
;;; The foreground wait
;;; ---------------------------------------------------------------------------

(test a-timed-wait-answers-the-batch-that-arrives
  (let* ((ctx (mounted-with-registry))
         (agent (stub-agent "a")))
    (agent-registry-enter (registry-of ctx) agent nil)
    (let ((service (service-of ctx)))
      (register-answerer ctx (nth-value 0 (make-provider "yes")))
      (let ((result (user-question-service-ask-timed
                     service (questions-request :agent agent) "c1" 1000)))
        (is (equal '("yes")
                   (coerce (getf (aref (getf result :answers) 0) :selected) 'list)))
        ;; The wait is gone once the call settles.
        (is (null (timed-wait-registered-p service agent "c1")))))))

(test a-timed-wait-without-an-answerer-answers-pending
  (let* ((ctx (mounted-with-registry))
         (agent (stub-agent "a")))
    (agent-registry-enter (registry-of ctx) agent nil)
    (let ((result (user-question-service-ask-timed (service-of ctx)
                                                   (questions-request :agent agent) "c2" 1000)))
      (is (equal '(:pending t :call-id "c2") result)))))

(test a-foreground-timeout-refusal-answers-pending
  (let* ((ctx (mounted-with-registry))
         (agent (stub-agent "a")))
    (agent-registry-enter (registry-of ctx) agent nil)
    (context-on ctx 'user-questions/request
                (lambda (request next)
                  (declare (ignore request next))
                  (error (make-condition 'user-question-error
                                         :code "ASK_TIMED_OUT"
                                         :message "the countdown ended"))))
    (is (equal '(:pending t :call-id "c3")
               (user-question-service-ask-timed (service-of ctx)
                                                (questions-request :agent agent) "c3" 1000)))))

(test an-invalid-or-duplicate-timed-wait-is-refused
  (let* ((ctx (mounted-with-registry))
         (agent (stub-agent "a"))
         (service (service-of ctx)))
    (agent-registry-enter (registry-of ctx) agent nil)
    (dolist (bad (list 0 -1 1.5 2147483648))
      (is (equal "BAD_TIMEOUT"
                 (ask-code (lambda ()
                             (user-question-service-ask-timed
                              service (questions-request :agent agent) "c4" bad))))))
    ;; A registered wait refuses the second call for the same id.
    (setf (gethash "c4" (eikonal.harness.interaction.user-questions::%waits-of service agent))
          (eikonal.harness.interaction.user-questions::%make-timed-question-wait
           :call-id "c4" :timeout-ms 1000))
    (is (equal "DUPLICATE_WAIT"
               (ask-code (lambda ()
                           (user-question-service-ask-timed
                            service (questions-request :agent agent) "c4" 1000)))))))

(test an-other-refusal-passes-through-a-timed-wait
  (let* ((ctx (mounted-with-registry))
         (agent (stub-agent "a")))
    (agent-registry-enter (registry-of ctx) agent nil)
    (context-on ctx 'user-questions/request
                (lambda (request next)
                  (declare (ignore request next))
                  (error (make-condition 'user-question-error
                                         :code "BAD_INTENT"
                                         :message "bad intent"))))
    (is (equal "BAD_INTENT"
               (ask-code (lambda ()
                           (user-question-service-ask-timed
                            (service-of ctx) (questions-request :agent agent) "c5" 1000)))))))
