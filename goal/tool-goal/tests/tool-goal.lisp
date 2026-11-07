;;;; tool-goal.lisp --- the model-facing goal tools
;;;;
;;;; Port of tests/tool-goal.spec.ts, its twenty-three cases in the same three
;;;; groups: registration and presentation (five), execution authority (eight),
;;;; and state transitions (ten).
;;;;
;;;; Differences from the original, recorded where each one bites:
;;;;
;;;;   The namespace-export case reads the plugin's registered metadata
;;;;     `expect('default' in toolGoal)' has no counterpart — a package has no
;;;;     default export — so the case reads what that shape exists to establish
;;;;     instead: the registered plugin spec's name, its inject list, and the
;;;;     callback it invokes.  `loader.unwrapExports' is a Cordis-plugin-loader
;;;;     detail this port does not carry.
;;;;   The two direct-config cases call the plugin function
;;;;     `toolGoal.apply(ctx, config)' is `(TOOL-GOAL ctx config)': the DEFPLUGIN
;;;;     callback itself, driven without the fiber so RESOLVE-TOOL-GOAL-CONFIG'S
;;;;     refusal and default are what the case reads.
;;;;   The resumed-fork case forks through the store
;;;;     The original builds a `Session.create' by hand from a snapshot, a header,
;;;;     and a log offset.  This port's `SESSION-STORE-FORK' is that construction,
;;;;     so the case uses it: a seeded child of the root's current prefix.
;;;;   A lifecycle edge is dispatched serially through the agent's own dispatcher
;;;;     `agentEvents(ctx, agent).serial('agent/created', …)' is
;;;;     `(AGENT-DISPATCH-SERIAL (AGENT-EVENTS ctx agent) 'agent/created …)'.
;;;;   Presentation tags and argument keys keep this port's spellings
;;;;     A card's `kind' is a keyword (`:READ', `:OTHER'), its raw-input key is
;;;;     `:RAW-INPUT', and model arguments are string-keyed wire objects — the JSON
;;;;     `{"objective": …}' a tool receives.

(in-package #:eikonal.harness.goal.tool-goal/tests)

(in-suite tool-goal-suite)

;;; ---------------------------------------------------------------------------
;;; Registration and presentation
;;; ---------------------------------------------------------------------------

(test registers-three-exclusive-tools-plus-guidance-and-disposes
  (let* ((harness (harness :config (list :blocked-after-consecutive-rounds 5)))
         (ctx (getf harness :ctx))
         (fiber (getf harness :fiber)))
    (is (equal '("create_goal" "get_goal" "update_goal")
               (mapcar (lambda (name) (tool-name (tool-of ctx name)))
                       '("create_goal" "get_goal" "update_goal"))))
    (dolist (name '("create_goal" "get_goal" "update_goal"))
      (is (equal (list :kind :exclusive)
                 (tool-runtime-execution-mode
                  (tools-of ctx)
                  (list :name name :arguments +empty-object+)))))
    (let ((section (section-of ctx "tool:goal")))
      (is (search "infer goal intent" (getf section :text)))
      (is (search "at least 5 consecutive goal rounds" (getf section :text))))
    (fiber-dispose fiber)
    (is (null (tool-of ctx "get_goal")))
    (is (null (section-of ctx "tool:goal")))))

(test uses-args-only-generic-render-intent-and-soft-fails-malformed-replay-args
  (let* ((harness (harness))
         (ctx (getf harness :ctx)))
    (is (equal (list :card :generic :title "Read current goal" :kind :read)
               (funcall (tool-present-call (tool-of ctx "get_goal")) +empty-object+)))
    (is (equal (list :card :generic :title "Create goal" :kind :other :raw-input "ship")
               (funcall (tool-present-call (tool-of ctx "create_goal"))
                        (list "objective" "ship"))))
    (is (equal (list :card :generic :title "Mark goal" :kind :other
                     :raw-input "Waiting for a human choice.")
               (funcall (tool-present-call (tool-of ctx "update_goal"))
                        (list "goal_id" "goal-1" "revision" 2 "action" "blocked"
                              "blocked_reason" "Waiting for a human choice."))))
    (is (equal (list :card :generic :title "Edit goal" :kind :other :raw-input "ship")
               (funcall (tool-present-call (tool-of ctx "update_goal"))
                        (list "goal_id" "goal-1" "revision" 2 "action" "edit"
                              "objective" "ship" "max_goal_rounds" 0
                              "blocked_reason" ""))))
    (is (equal (list :card :generic :title "Edit goal" :kind :other :raw-input 8)
               (funcall (tool-present-call (tool-of ctx "update_goal"))
                        (list "goal_id" "goal-1" "revision" 2 "action" "edit"
                              "objective" "" "max_goal_rounds" 8
                              "blocked_reason" ""))))
    (is (equal (list :card :generic :title "Resume goal" :kind :other :raw-input "goal-1")
               (funcall (tool-present-call (tool-of ctx "update_goal"))
                        (list "goal_id" "goal-1" "revision" 2 "action" "resume"
                              "objective" "" "max_goal_rounds" 0
                              "blocked_reason" ""))))
    (is (null (funcall (tool-present-call (tool-of ctx "update_goal"))
                       (list "wrong" t))))))

(test has-the-loader-safe-namespace-export-shape
  (let ((spec (lookup-plugin 'tool-goal)))
    (is (not (null spec)))
    (is (equal "tool-goal" (plugin-spec-name spec)))
    (is (equal +tool-goal-inject+ (plugin-spec-inject spec)))
    (is (eq (find-class 'tool-goal) (plugin-spec-callback spec)))))

(test fails-invalid-direct-config-before-registering-anything
  (let ((ctx (config-ctx)))
    (is (signalled-with "blockedAfterConsecutiveRounds must be a positive safe integer"
                        (lambda ()
                          (cordis:activate-plugin-class 'tool-goal ctx (list :blocked-after-consecutive-rounds 1.5)))))
    (is (null (tool-of ctx "get_goal")))))

(test resolves-the-direct-apply-default-before-registration
  (let ((ctx (config-ctx)))
    (cordis:activate-plugin-class 'tool-goal ctx '())
    (let ((section (section-of ctx "tool:goal")))
      (is (search "at least 3 consecutive goal rounds" (getf section :text))))))

;;; ---------------------------------------------------------------------------
;;; Execution authority
;;; ---------------------------------------------------------------------------

(test lets-a-root-model-infer-create-intent-from-its-accepted-human-turn
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root)))
    (open-turn root (list :kind :user) "请持续工作直到这个功能完成")
    (let* ((result (execute ctx "create_goal"
                            (list "objective" "Finish the feature" "max_goal_rounds" 9)
                            agent))
           (goal (result-goal result)))
      (is (matches goal (list "objective" "Finish the feature" "revision" 1
                              "phase" "active" "maxGoalRounds" 9)))
      (is (equal "armed" (field (result-json result) "activation")))
      (is (equal "Finish the feature"
                 (getf (goal-service-get (goals-of ctx) agent) :objective))))))

(test rejects-agentless-driverless-non-human-and-live-child-creation
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root)))
    (let ((agentless (execute ctx "get_goal" +empty-object+)))
      (is (equal "GOAL_TOOL_AGENT_REQUIRED" (error-code agentless))))

    (open-turn root (list :kind :user))
    (let ((driverless (tool-runtime-execute
                       (tools-of ctx)
                       (list :signal *tool-signal* :call-id (mint-call)
                             :name "get_goal" :arguments +empty-object+
                             :agent (stub-agent root)))))
      (is (equal "GOAL_TOOL_DRIVER_REQUIRED" (error-code driverless))))
    (close-turn root 1)

    (open-turn root (list :kind :plugin :plugin "test"))
    (let ((non-human (execute ctx "create_goal" (list "objective" "forged")
                              (stub-agent root))))
      (is (equal "GOAL_TOOL_AUTHORITY_REQUIRED" (error-code non-human))))
    (close-turn root 2)

    (let ((child (spawn-stub ctx (mint "goal-tool-child"))))
      (agent-registry-enter (agents-of ctx) (stub-agent child) (stub-agent root))
      (agent-registry-announce (agents-of ctx) (stub-agent child) :startup)
      (open-turn child (list :kind :user))
      (let ((child-result (execute ctx "create_goal" (list "objective" "child goal")
                                   (stub-agent child))))
        (is (equal "GOAL_TOOL_AUTHORITY_REQUIRED" (error-code child-result)))))))

(test rejects-stale-agent-objects-and-agents-outside-running-status
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root)))
    (open-turn root (list :kind :user))
    ;; A distinct agent object over root's exact session: same id, not the live
    ;; registered instance, so the executor must reject it.
    (let* ((stale (stub-agent (spawn-stub ctx (mint "goal-tool-stale")
                                          (stub-session root))))
           (stale-result (execute ctx "get_goal" +empty-object+ stale stale)))
      (is (equal "GOAL_TOOL_DRIVER_REQUIRED" (error-code stale-result))))
    (setf (agent-status (stub-agent root)) :idle)
    (let ((idle-result (execute ctx "get_goal" +empty-object+ (stub-agent root))))
      (is (equal "GOAL_TOOL_DRIVER_REQUIRED" (error-code idle-result))))))

(test treats-a-fork-resumed-as-a-runtime-root-as-direct-human-authority
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (original-turn (open-turn root (list :kind :user)))
         (created (goal-service-create (goals-of ctx) (stub-agent root)
                                       (list :objective "resume the fork"))))
    (close-turn root original-turn)
    (let* ((fork-session (session-store-fork (store-of ctx) ctx (stub-session root)
                                             nil "goal-tool-resumed-fork"))
           (fork (spawn-stub ctx (session-id fork-session) fork-session)))
      (agent-registry-register (agents-of ctx) ctx (stub-agent fork))
      (is (matches (goal-service-get (goals-of ctx) (stub-agent fork))
                   (list :id (getf created :id) :activation :disarmed)))
      (open-turn fork (list :kind :user) "继续这个目标")
      (let ((resumed (execute ctx "update_goal"
                              (list "goal_id" (getf created :id)
                                    "revision" (getf created :revision)
                                    "action" "resume")
                              (stub-agent fork))))
        (is (matches (result-goal resumed)
                     (list "id" (getf created :id) "revision" 2 "phase" "active")))))))

(test rejects-calls-before-a-turn-and-after-its-end-boundary
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root)))
    (is (equal "GOAL_TOOL_DRIVER_REQUIRED"
               (error-code (execute ctx "get_goal" +empty-object+ (stub-agent root)))))
    (let ((turn (open-turn root (list :kind :user))))
      (close-turn root turn)
      (is (equal "GOAL_TOOL_DRIVER_REQUIRED"
                 (error-code (execute ctx "get_goal" +empty-object+ (stub-agent root))))))))

(test rejects-terminal-reporting-without-human-input-or-a-current-goal-round
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root)))
    (open-turn root (list :kind :plugin :plugin "test"))
    (is (equal "GOAL_TOOL_AUTHORITY_REQUIRED"
               (error-code (execute ctx "update_goal"
                                    (list "goal_id" "goal-missing" "revision" 1
                                          "action" "complete")
                                    (stub-agent root)))))
    (is (equal "GOAL_TOOL_AUTHORITY_REQUIRED"
               (error-code (execute ctx "update_goal"
                                    (list "goal_id" "goal-missing" "revision" 1
                                          "action" "pause" "objective" "probe")
                                    (stub-agent root)))))))

(test accepts-direct-human-steering-in-a-goal-sourced-root-turn
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root))
         (human-turn (open-turn root (list :kind :user)))
         (created (goal-service-create (goals-of ctx) agent (list :objective "steer me"))))
    (close-turn root human-turn)
    (open-turn root (list :kind :goal :goal-id (getf created :id)
                          :revision (getf created :revision) :round 1))
    (session-append (stub-session root) :user/message
                    (create-user-message (vector (list :type :text :text "pause now"))
                                         (list :kind :user))
                    :surface-op :append)
    (let ((paused (execute ctx "update_goal"
                           (list "goal_id" (getf created :id)
                                 "revision" (getf created :revision)
                                 "action" "pause")
                           agent)))
      (is (matches (result-goal paused) (list "phase" "paused" "revision" 2))))))

(test rejects-an-initiator-different-from-exec-agent
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root)))
    (let ((other (spawn-stub ctx (mint "goal-tool-other"))))
      (agent-registry-register (agents-of ctx) ctx (stub-agent other))
      (open-turn other (list :kind :user))
      (let ((result (execute ctx "get_goal" +empty-object+
                             (stub-agent other) (stub-agent root))))
        (is (equal "GOAL_TOOL_DRIVER_REQUIRED" (error-code result)))))))

;;; ---------------------------------------------------------------------------
;;; State transitions
;;; ---------------------------------------------------------------------------

(test reads-null-then-edits-and-pauses-by-exact-revision-in-one-human-turn
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root)))
    (open-turn root (list :kind :user))
    (is (same (result-json (execute ctx "get_goal" +empty-object+ agent))
              (list "goal" 'null)))
    (let* ((goal (result-goal (execute ctx "create_goal" (list "objective" "old")
                                       agent)))
           (edited (result-goal (execute ctx "update_goal"
                                         (list "goal_id" (field goal "id")
                                               "revision" (field goal "revision")
                                               "action" "edit"
                                               "objective" "new" "max_goal_rounds" 8)
                                         agent))))
      (is (matches edited (list "objective" "new" "revision" 2 "maxGoalRounds" 8)))
      (let ((paused (result-goal (execute ctx "update_goal"
                                          (list "goal_id" (field edited "id")
                                                "revision" (field edited "revision")
                                                "action" "pause")
                                          agent))))
        (is (matches paused (list "phase" "paused" "revision" 3)))
        (is (equal "GOAL_TOOL_RESUME_PAUSED"
                   (error-code (execute ctx "update_goal"
                                        (list "goal_id" (field paused "id")
                                              "revision" (field paused "revision")
                                              "action" "resume")
                                        agent))))
        (is (matches (goal-service-resume (goals-of ctx) agent
                                          (list :id (field paused "id")
                                                :revision (field paused "revision")))
                     (list :phase :active :revision 4)))))))

(test rejects-update-goal-resume-of-a-durable-paused-goal-in-a-later-human-turn
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root))
         (first-turn (open-turn root (list :kind :user)))
         (created (result-goal (execute ctx "create_goal" (list "objective" "pause me")
                                        agent))))
    (let ((goal (result-goal (execute ctx "update_goal"
                                      (list "goal_id" (field created "id")
                                            "revision" (field created "revision")
                                            "action" "pause")
                                      agent))))
      (close-turn root first-turn)
      (open-turn root (list :kind :user) "later unrelated request")
      (is (equal "GOAL_TOOL_RESUME_PAUSED"
                 (error-code (execute ctx "update_goal"
                                      (list "goal_id" (field goal "id")
                                            "revision" (field goal "revision")
                                            "action" "resume")
                                      agent))))
      (is (matches (goal-service-get (goals-of ctx) agent)
                   (list :phase :paused :activation :disarmed))))))

(test injects-one-wrap-up-instruction-for-an-autonomous-completion
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root))
         (human-turn (open-turn root (list :kind :user)))
         (created (goal-service-create (goals-of ctx) agent
                                       (list :objective "pause cleanly")))
         (paused (execute ctx "update_goal"
                          (list "goal_id" (getf created :id)
                                "revision" (getf created :revision)
                                "action" "pause")
                          agent)))
    (is (matches (result-goal paused) (list "phase" "paused")))
    (is (null (getf paused :concludes-turn)))
    (is (null (getf paused :additional-contexts)))
    (let ((resumed (goal-service-resume (goals-of ctx) agent
                                        (list :id (getf created :id) :revision 2))))
      (close-turn root human-turn)
      (open-turn root (list :kind :goal :goal-id (getf created :id)
                            :revision (getf resumed :revision) :round 1))
      (let* ((complete (execute ctx "update_goal"
                                (list "goal_id" (getf created :id)
                                      "revision" (getf resumed :revision)
                                      "action" "complete")
                                agent))
             (contexts (getf complete :additional-contexts)))
        (is (matches (result-goal complete) (list "phase" "complete")))
        (is (null (getf complete :concludes-turn)))
        (is (= 1 (length contexts)))
        (is (same (message-source (aref contexts 0))
                  (list :kind :tool-goal :form :notice
                        :summary "complete: pause cleanly")))
        (let ((block (aref (message-content (aref contexts 0)) 0)))
          (is (eq (getf block :type) :text))
          (is (search "<goal_complete>" (getf block :text)))
          (is (search "\"pause cleanly\"" (getf block :text)))
          (is (search "Do not call any more tools in this run; further work waits for the user's next instruction."
                      (getf block :text))))))))

(test completes-without-a-wrap-up-instruction-under-direct-human-authority
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root)))
    (open-turn root (list :kind :user))
    (let* ((created (goal-service-create (goals-of ctx) agent
                                         (list :objective "finish now")))
           (complete (execute ctx "update_goal"
                              (list "goal_id" (getf created :id)
                                    "revision" (getf created :revision)
                                    "action" "complete")
                              agent)))
      (is (matches (result-goal complete) (list "phase" "complete")))
      (is (null (getf complete :concludes-turn)))
      (is (null (getf complete :additional-contexts))))))

(test rearms-a-restored-active-goal-only-after-a-new-direct-human-prompt
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root))
         (turn (open-turn root (list :kind :user)))
         (created (goal-service-create (goals-of ctx) agent
                                       (list :objective "continue later"))))
    (close-turn root turn)
    (agent-dispatch-serial (agent-events ctx agent) 'agent/created (list :source :resume))
    (is (eq :disarmed (getf (goal-service-get (goals-of ctx) agent) :activation)))
    (setf turn (open-turn root (list :kind :user) "继续"))
    (let ((resumed (execute ctx "update_goal"
                            (list "goal_id" (getf created :id)
                                  "revision" (getf created :revision)
                                  "action" "resume")
                            agent)))
      (is (matches (result-goal resumed) (list "phase" "active" "revision" 2)))
      (is (equal "armed" (field (result-json resumed) "activation"))))
    (close-turn root turn)))

(test returns-structured-domain-and-conditional-argument-failures
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root)))
    (open-turn root (list :kind :user))
    (is (equal "GOAL_INVALID_OBJECTIVE"
               (error-code (execute ctx "create_goal" (list "objective" " ") agent))))
    (let* ((created (goal-service-create (goals-of ctx) agent (list :objective "valid")))
           (id (getf created :id))
           (revision (getf created :revision))
           (update (lambda (args) (execute ctx "update_goal" args agent))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" id "revision" revision
                                            "action" "pause"
                                            "objective" "not valid for pause")))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" id "revision" revision
                                            "action" "complete" "max_goal_rounds" 2)))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" id "revision" revision
                                            "action" "blocked")))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" id "revision" revision
                                            "action" "blocked" "blocked_reason" " ")))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" id "revision" revision
                                            "action" "complete"
                                            "blocked_reason" "Not a blocker.")))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" id "revision" revision
                                            "action" "edit" "objective" "still valid"
                                            "blocked_reason" "Not valid for edit.")))))
      (is (equal "GOAL_TOOL_INVALID_UPDATE"
                 (error-code (funcall update
                                      (list "goal_id" "" "revision" 0
                                            "action" "edit" "objective" "x"))))))))

(test accepts-only-empty-fillers-in-fields-unused-by-the-selected-action
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root)))
    (open-turn root (list :kind :user))
    (let ((goal (goal-service-create (goals-of ctx) agent (list :objective "valid"))))
      (let ((edited (result-goal (execute ctx "update_goal"
                                          (list "goal_id" (getf goal :id)
                                                "revision" (getf goal :revision)
                                                "action" "edit" "objective" "edited"
                                                "max_goal_rounds" 0 "blocked_reason" "")
                                          agent))))
        (is (matches edited (list "objective" "edited")))
        (setf goal (goal-service-get (goals-of ctx) agent))
        (let ((capped (result-goal (execute ctx "update_goal"
                                            (list "goal_id" (getf goal :id)
                                                  "revision" (getf goal :revision)
                                                  "action" "edit" "objective" ""
                                                  "max_goal_rounds" 8 "blocked_reason" "")
                                            agent))))
          (is (matches capped (list "objective" "edited" "maxGoalRounds" 8)))
          (setf goal (goal-service-get (goals-of ctx) agent))
          (let ((paused (result-goal (execute ctx "update_goal"
                                              (list "goal_id" (getf goal :id)
                                                    "revision" (getf goal :revision)
                                                    "action" "pause" "objective" ""
                                                    "max_goal_rounds" 0 "blocked_reason" "")
                                              agent))))
            (is (matches paused (list "phase" "paused" "objective" "edited")))
            (setf goal (goal-service-get (goals-of ctx) agent))
            (setf goal (goal-service-resume (goals-of ctx) agent
                                            (list :id (getf goal :id)
                                                  :revision (getf goal :revision))))
            (setf goal (goal-service-disarm (goals-of ctx) agent))
            (let ((resumed (result-goal (execute ctx "update_goal"
                                                 (list "goal_id" (getf goal :id)
                                                       "revision" (getf goal :revision)
                                                       "action" "resume" "objective" ""
                                                       "max_goal_rounds" 0
                                                       "blocked_reason" "")
                                                 agent))))
              (is (matches resumed (list "phase" "active" "objective" "edited")))
              (setf goal (goal-service-get (goals-of ctx) agent))
              (let ((blocked (result-goal (execute ctx "update_goal"
                                                   (list "goal_id" (getf goal :id)
                                                         "revision" (getf goal :revision)
                                                         "action" "blocked" "objective" ""
                                                         "max_goal_rounds" 0
                                                         "blocked_reason" "actual blocker")
                                                   agent))))
                (is (matches blocked (list "phase" "blocked")))
                (setf goal (goal-service-resume (goals-of ctx) agent
                                                (list :id (getf goal :id)
                                                      :revision (1+ (getf goal :revision)))))
                (let ((complete (result-goal (execute ctx "update_goal"
                                                      (list "goal_id" (getf goal :id)
                                                            "revision" (getf goal :revision)
                                                            "action" "complete"
                                                            "objective" ""
                                                            "max_goal_rounds" 0
                                                            "blocked_reason" "")
                                                      agent))))
                  (is (matches complete
                               (list "phase" "complete" "objective" "edited"))))))))))))

(test allows-exact-goal-rounds-to-complete-but-not-edit-or-pause
  (let* ((harness (harness))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root))
         (human-turn (open-turn root (list :kind :user)))
         (created (goal-service-create (goals-of ctx) agent
                                       (list :objective "round-owned"))))
    (close-turn root human-turn)
    (open-turn root (list :kind :goal :goal-id (getf created :id)
                          :revision (getf created :revision) :round 1))
    (is (equal "GOAL_TOOL_AUTHORITY_REQUIRED"
               (error-code (execute ctx "update_goal"
                                    (list "goal_id" (getf created :id)
                                          "revision" (getf created :revision)
                                          "action" "edit" "objective" "forbidden")
                                    agent))))
    (let ((complete (execute ctx "update_goal"
                             (list "goal_id" (getf created :id)
                                   "revision" (getf created :revision)
                                   "action" "complete")
                             agent)))
      (is (matches (result-goal complete)
                   (list "phase" "complete" "revision" 2 "roundsStarted" 1))))))

(test enforces-the-configured-model-self-block-lower-bound-across-admitted-rounds
  (let* ((harness (harness :config (list :blocked-after-consecutive-rounds 3)))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root))
         (turn (open-turn root (list :kind :user)))
         (created (goal-service-create (goals-of ctx) agent
                                       (list :objective "blocked eventually")))
         (ref-id (getf created :id))
         (ref-revision (getf created :revision))
         (reason "The required credential is still unavailable."))
    (close-turn root turn)
    (loop for round from 1 to 2
          do (setf turn (open-turn root (list :kind :goal :goal-id ref-id
                                              :revision ref-revision :round round)))
             (is (equal "GOAL_TOOL_BLOCK_THRESHOLD"
                        (error-code (execute ctx "update_goal"
                                             (list "goal_id" ref-id
                                                   "revision" ref-revision
                                                   "action" "blocked"
                                                   "blocked_reason" reason)
                                             agent))))
             (close-turn root turn))
    (open-turn root (list :kind :goal :goal-id ref-id :revision ref-revision :round 3))
    (let* ((blocked (execute ctx "update_goal"
                             (list "goal_id" ref-id "revision" ref-revision
                                   "action" "blocked" "blocked_reason" reason)
                             agent))
           (contexts (getf blocked :additional-contexts)))
      (is (matches (result-goal blocked)
                   (list "phase" "blocked"
                         "blockedReason" (list "code" "model-reported" "message" reason)
                         "roundsStarted" 3)))
      (is (null (getf blocked :concludes-turn)))
      (is (= 1 (length contexts)))
      (let ((block (aref (message-content (aref contexts 0)) 0)))
        (is (eq (getf block :type) :text))
        (is (search "<goal_blocked>" (getf block :text)))
        (is (search reason (getf block :text)))
        (is (search "Do not call any more tools in this run; further work waits for the user's next instruction."
                    (getf block :text)))))))

(test lets-direct-human-authority-block-before-the-model-threshold
  (let* ((harness (harness :config (list :blocked-after-consecutive-rounds 9)))
         (ctx (getf harness :ctx))
         (root (getf harness :root))
         (agent (stub-agent root)))
    (open-turn root (list :kind :user))
    (let* ((created (goal-service-create (goals-of ctx) agent
                                         (list :objective "human stop")))
           (blocked (execute ctx "update_goal"
                             (list "goal_id" (getf created :id)
                                   "revision" (getf created :revision)
                                   "action" "blocked"
                                   "blocked_reason"
                                   "The user asked to stop until a prerequisite is available.")
                             agent)))
      (is (matches (result-goal blocked)
                   (list "phase" "blocked"
                         "blockedReason"
                         (list "code" "model-reported"
                               "message" "The user asked to stop until a prerequisite is available.")
                         "roundsStarted" 0)))
      (is (null (getf blocked :concludes-turn)))
      (is (null (getf blocked :additional-contexts))))))
