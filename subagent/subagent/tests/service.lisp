;;;; service.lisp --- the SubagentRuntime service
;;;;
;;;; Port of `packages/subagent/subagent/tests/service.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `await' is a plain call, so a case has no promise to await
;;;;     The original awaits `start', `drain…', and `run.result'.  Every one of
;;;;     those answers directly here, so a case calls it and reads the answer.
;;;;   A deferred provider defers its RESULT, not its run
;;;;     `start: () => ready.promise' delays the run itself, and the original
;;;;     asserts that no lifecycle edge is published while that promise is pending.
;;;;     A Common Lisp provider answers its run synchronously, so the pending half
;;;;     is the completion: the deferred case asserts that the start edge precedes
;;;;     the terminal one and that a still-unsettled result has published nothing.
;;;;   The dispatched carrier is observed through its scope, not through `this'
;;;;     `ctx.on(…, function (info) { carrierKeyOf(this) })' reads the receiving
;;;;     carrier off `this'.  A Common Lisp listener has no `this', so the carrier's
;;;;     effect is observed the way it is defined: a listener registered inside the
;;;;     delegating parent's scope hears the pair, and one registered inside another
;;;;     scope does not.
;;;;   A rejected provider start is a signalling provider
;;;;     `start: async () => { throw … }' is `start' that signals; the registry has
;;;;     no promise to reject, so the error propagates out of START-START itself.
;;;;   A failed catalog append delegates from a parent with no session
;;;;     See SUITE.LISP for why the original's `append' spy has no counterpart.
;;;;   The unhandled-rejection checkpoints are gone
;;;;     `await new Promise(setImmediate)' and `await Promise.resolve()' exist to
;;;;     cross Node's microtask checkpoints so a rejection is observed at the right
;;;;     time.  Settlement is synchronous here, so there is no checkpoint to cross.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(test releases-its-catalog-projection-binding-with-the-service-fiber
  "The three units register through the injected context, so they leave with it."
  (let* ((ctx (make-context))
         (registry-plugin (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx))
         (fiber (load-plugin ctx 'subagent-runtime))
         (registry (context-get ctx +session-projections-service-name+))
         (parent (session-create "catalog-parent")))
    (declare (ignore registry-plugin))
    (session-append parent :subagent/catalog
                    (list :version 0 :child-id "catalog-child"
                          :child-created-at 1 :mode :one-shot))
    (let ((snapshot (session-projection-registry-snapshot registry parent)))
      (is (= 1 (length (json-object-field (getf snapshot :values) "subagentCatalog")))))
    (fiber-dispose fiber)
    (multiple-value-bind (state present)
        (session-projection-registry-state-of registry parent "subagentCatalog")
      (declare (ignore state))
      (is (not present)))))

(test registers-lists-looks-up-starts-and-removes-providers
  (multiple-value-bind (ctx runtime) (service)
    (let ((added '()) (removed '()) (stub (make-stub :name "alpha")))
      (context-on ctx 'subagent/provider-added
                  (lambda (provider) (push (subagent-provider-name provider) added)))
      (context-on ctx 'subagent/provider-removed
                  (lambda (name) (push name removed)))
      (let* ((provider (stub-provider stub))
             (dispose (register runtime provider)))
        (is (equalp (vector "alpha") (subagent-runtime-list runtime)))
        (is (eq provider (subagent-runtime-get-provider runtime "alpha")))
        (let ((run (subagent-runtime-start runtime "alpha" (base-request))))
          (is (eq :completed
                  (subagent-result-stop-reason
                   (job-completion-await (subagent-run-result run)))))
          (is (= 1 (stub-start-count stub))))
        (funcall dispose)
        (is (equal '("alpha") (nreverse added)))
        (is (equal '("alpha") (nreverse removed)))
        (is (null (subagent-runtime-get-provider runtime "alpha")))))))

(test rolls-registration-back-when-provider-added-throws
  (multiple-value-bind (ctx runtime) (service)
    (context-on ctx 'subagent/provider-added
                (lambda (provider)
                  (declare (ignore provider))
                  (error "added boom")))
    (is (eq t (signalled-with "added boom"
                        (lambda () (register runtime (stub-provider (make-stub :name "alpha")))))))
    (is (null (subagent-runtime-get-provider runtime "alpha")))))

(test rejects-duplicate-and-absent-provider-names-with-typed-errors
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    (register runtime (stub-provider (make-stub :name "dup")))
    (is (eq t (signalled-code :duplicate-provider
                        (lambda () (register runtime (stub-provider (make-stub :name "dup")))))))
    (is (eq t (signalled-code :no-provider
                        (lambda () (subagent-runtime-start runtime "missing" (base-request))))))))

(test resolves-the-one-shot-descriptor-without-continuation-operations
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    (let ((stub (make-stub :name "one-shot"))
          (request (base-request)))
      (register runtime (stub-provider stub))
      (subagent-runtime-start runtime "one-shot" request)
      (is (equal (list :version +subagent-descriptor-version+
                       :mode :one-shot
                       :provider "one-shot")
                 (getf (stub-last-request stub) :descriptor)))
      ;; The resolved request is a fresh plist: the caller's own is untouched.
      (is (not (member :descriptor request))))))

(test drains-are-accepted-no-ops-when-no-manager-was-bound
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    ;; Without `ctx.agents' no manager exists, so nothing was ever materialized,
    ;; which is what each of these no-ops reports.
    (is (null (subagent-runtime-drain-continuable-descendants runtime '())))
    (is (null (subagent-runtime-drain-continuable-children
               runtime (fake-parent) (list "child"))))))

(test interrupt-is-an-accepted-no-op-when-no-manager-was-bound
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    ;; Without a continuation manager no live Activation can exist, so there is
    ;; nothing to stop and nothing to authorize against.
    (is (not (signals-p
              (lambda ()
                (subagent-runtime-interrupt runtime "child"
                                            (list :kind :user
                                                  :parent-session-id "parent-1"))))))))

(test rejects-continuable-operations-when-their-runtime-services-are-absent
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    (is (eq t (signalled-code
         :continuation-unavailable
         (lambda ()
           (subagent-runtime-start-continuable
            runtime
            (list :provider "unused" :label "unused child"
                  :request (base-request) :signal (make-abort-signal)))))))
    (is (eq t (signalled-code
         :continuation-unavailable
         (lambda ()
           (subagent-runtime-send-message
            runtime (fake-parent) "child"
            (vector (list :type :text :text "hello"))
            (list :signal (make-abort-signal)))))))))

(test rejects-unsupported-capabilities-before-provider-startup
  (dolist (case (list (list "agentOptions" (list :agent-options (list :model "child-model")))
                      (list "outputSchema" (list :output-schema (list "type" "object")))
                      (list "depthLimit" (list :max-depth 1))
                      (list "toolFilter" (list :tool-filter (list :deny (list "bash"))))
                      (list "persona" (list :persona "reviewer"))
                      (list "agentPreset" (list :agent-preset "focused"))))
    (destructuring-bind (capability override) case
      (declare (ignore capability))
      (multiple-value-bind (ctx runtime) (service)
        (declare (ignore ctx))
        (let ((stub (make-stub :name "weak" :capabilities +no-caps+)))
          (register runtime (stub-provider stub))
          (is (eq t (signalled-code :unsupported-capability
                              (lambda ()
                                (subagent-runtime-start
                                 runtime "weak" (apply #'base-request override))))))
          (is (= 0 (stub-start-count stub))))))))

(test validates-depth-and-schema-semantics-before-provider-startup
  (multiple-value-bind (ctx runtime) (service)
    (declare (ignore ctx))
    (let ((stub (make-stub :name "strong")))
      (register runtime (stub-provider stub))
      (is (eq t (signalled-with "non-negative safe integer"
                          (lambda ()
                            (subagent-runtime-start runtime "strong"
                                                    (base-request :max-depth -1))))))
      (is (signals-p (lambda ()
                       (subagent-runtime-start
                        runtime "strong"
                        (base-request :output-schema (list "type" "string"))))))
      (is (= 0 (stub-start-count stub)))
      (is (null (assert-subagent-max-depth nil))))))

(test publishes-the-lifecycle-pair-in-order-and-keeps-the-parent-scope
  (multiple-value-bind (ctx runtime) (service)
    (let ((stub (make-stub :name "deferred" :capabilities +no-caps+ :deferred t))
          (parent (fake-parent "delegator"))
          (events '()) (run-ids '()))
      (register runtime (stub-provider stub))
      (let ((own-scope (create-scope ctx parent))
            (foreign-scope (create-scope ctx (fake-parent "other"))))
        (dolist (name (list 'subagent/start 'subagent/end))
          ;; The name is captured per iteration: a listener receives only the
          ;; payload, and the loop variable would otherwise hold the last name.
          (let ((event-name (string-downcase (symbol-name name))))
            (context-on (scope-ctx own-scope) name
                        (lambda (&rest arguments)
                          (push event-name events)
                          (push (getf (first arguments) :run-id) run-ids)))))
        ;; A listener inside another delegating parent's scope hears nothing.
        (context-on (scope-ctx foreign-scope) 'subagent/start
                    (lambda (&rest arguments)
                      (declare (ignore arguments))
                      (push "foreign" events)))
        (subagent-runtime-start runtime "deferred" (base-request :parent parent))
        (is (equal '("subagent/start") (nreverse (copy-list events))))
        (job-completion-settle (stub-completion stub) (stub-outcome stub))
        (is (equal '("subagent/start" "subagent/end") (nreverse (copy-list events))))
        (is (not (member "foreign" events :test #'equal)))
        ;; Both edges share one run identity.
        (is (= 2 (length run-ids)))
        (is (equal (first run-ids) (second run-ids)))))))

(test mints-distinct-lifecycle-identities-when-provider-and-child-ids-repeat
  (multiple-value-bind (ctx runtime) (service)
    (let ((stub (make-stub :name "reused"))
          (run-ids '()))
      (register runtime (stub-provider stub))
      (context-on ctx 'subagent/start
                  (lambda (info) (push (subagent-run-info-run-id info) run-ids)))
      (subagent-runtime-start runtime "reused" (base-request))
      (subagent-runtime-start runtime "reused" (base-request))
      (is (= 2 (length run-ids)))
      (is (= 2 (length (remove-duplicates run-ids :test #'equal)))))))

(test emits-no-run-lifecycle-when-provider-startup-refuses
  (multiple-value-bind (ctx runtime) (service)
    (let ((lifecycle '()))
      (register runtime
                (make-subagent-provider
                 :name "failed" :capabilities +no-caps+ :inherits-parent-context nil
                 :start (lambda (request)
                          (declare (ignore request))
                          (error "setup rolled back"))))
      (dolist (name (list 'subagent/start 'subagent/end))
        (context-on ctx name (lambda (&rest arguments)
                               (declare (ignore arguments))
                               (push name lifecycle))))
      (is (eq t (signalled-with "setup rolled back"
                          (lambda () (subagent-runtime-start runtime "failed" (base-request))))))
      (is (null lifecycle)))))

(test disposes-the-run-and-re-signals-a-catalog-append-failure
  (multiple-value-bind (ctx runtime) (service)
    (let* ((child-session (session-create "catalog-child"))
           (child (local-agent child-session))
           (parent (make-instance 'agent :id "catalog-parent" :session nil
                                        :inbox nil :ctx nil))
           (stub (make-stub :name "catalog-failure" :capabilities +no-caps+
                            :local-agent child)))
      (capture-logger-warnings ctx)
      (register runtime (stub-provider stub))
      ;; Without a session the catalog append cannot run, which is the failure
      ;; the original produces by making `append' throw.
      (is (signals-p (lambda ()
                       (subagent-runtime-start runtime "catalog-failure"
                                               (base-request :parent parent)))))
      (is (= 1 (stub-dispose-count stub)))
      (is (null (recorded-warnings)))
      ;; A teardown that also fails is contained and warned about.
      (setf (stub-dispose-failure stub)
            (make-condition 'simple-error :format-control "dispose also failed"))
      (is (signals-p (lambda ()
                       (subagent-runtime-start runtime "catalog-failure"
                                               (base-request :parent parent)))))
      (is (= 1 (length (recorded-warnings))))
      (is (warned-about "disposal after catalog append failure also failed")))))

(test emits-an-enriched-end-event-and-maps-a-result-rejection-to-error
  (multiple-value-bind (ctx runtime) (service)
    (let ((ended '()))
      (context-on ctx 'subagent/end (lambda (info) (push info ended)))
      (register runtime
                (stub-provider
                 (make-stub :name "completed" :capabilities +no-caps+
                            :outcome (list :output (vector (list :type :text :text "answer"))
                                           :stop-reason :completed))))
      (subagent-runtime-start runtime "completed" (base-request))
      (let ((info (first ended)))
        (is (eq :completed (subagent-run-end-info-stop-reason info)))
        (is (equalp (vector (list :type :text :text "answer"))
                    (subagent-run-end-info-last-assistant-message info))))
      ;; The terminal edge omits the output member when the child produced none.
      (setf ended '())
      (register runtime
                (stub-provider
                 (make-stub :name "silent" :capabilities +no-caps+
                            :outcome (list :output (vector) :stop-reason :completed))))
      (subagent-runtime-start runtime "silent" (base-request))
      (is (not (member :last-assistant-message (first ended))))
      ;; A rejected result settles the run as an error.
      (setf ended '())
      (let ((stub (make-stub :name "infra" :capabilities +no-caps+ :deferred t)))
        (register runtime (stub-provider stub))
        (subagent-runtime-start runtime "infra" (base-request))
        (job-completion-fail (stub-completion stub) (make-condition 'error))
        (is (eq :error (subagent-run-end-info-stop-reason (first ended))))))))

(test contains-a-throwing-lifecycle-listener
  (multiple-value-bind (ctx runtime) (service)
    (let ((heard '()))
      (capture-logger-warnings ctx)
      (context-on ctx 'subagent/provider-removed
                  (lambda (name)
                    (declare (ignore name))
                    (error "sync boom")))
      (context-on ctx 'subagent/provider-removed
                  (lambda (name) (push name heard)))
      (let ((dispose (register runtime (stub-provider (make-stub :name "contained")))))
        (funcall dispose))
      (is (equal '("contained") heard))
      (is (warned-about "sync boom")))))

(test the-error-taxonomy-carries-the-code
  (let ((error (make-condition 'subagent-error :message "boom" :code :no-provider)))
    (is (typep error 'error))
    ;; The original's `SubagentError' extends `HarnessError', so a tool result that
    ;; classifies failures by walking HARNESS.ERROR keeps this family's code and
    ;; cause chain instead of dropping both.
    (is (typep error 'eikonal.harness.native.llm:harness.error))
    (is (eq :no-provider (subagent-error-code error)))
    (is (equal "boom" (subagent-error-message error)))
    (is (eq :no-provider (subagent-error-code (make-condition 'no-provider-error
                                                             :message "boom"
                                                             :provider-name "x"))))))
