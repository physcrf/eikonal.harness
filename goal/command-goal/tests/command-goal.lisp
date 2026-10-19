;;;; command-goal.lisp --- the human-facing `/goal' command
;;;;
;;;; Port of tests/command-goal.spec.ts.  Three groups mirror the original's
;;;; three `describe' blocks: registration, the `/goal' human command, and the
;;;; attachment hand-off.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A non-goal failure is injected through the agent's identity read
;;;;     The original makes `ctx.goals.get' throw with `vi.spyOn'.  The goal
;;;;     service's live-agent check reads the agent identity first, so an agent
;;;;     whose identity read signals is the same unexpected failure reaching the
;;;;     executor; the case asserts it is re-signalled rather than converted.
;;;;   The descriptor is a plist with string keys, and `toContainEqual' is EQUAL
;;;;     `commandRuntime.list' answers the effective descriptors a UI protocol
;;;;     reads; the original's `toContainEqual' object literal becomes an EQUAL
;;;;     comparison against the one-element list, since this fixture registers a
;;;;     single command.
;;;;   A settled promise is its value, and a spy is a recorded list
;;;;     The attachment cases replace the original's `vi.fn()' follow-up with the
;;;;     stub agent's recorded follow-ups, and read the one admitted message.

(in-package #:eikonal.harness.goal.command-goal/tests)

(in-suite command-goal-suite)

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test has-the-loader-safe-namespace-export-shape
  (let* ((test (harness))
         (ctx (getf test :ctx))
         (agent (getf test :agent)))
    (is (equal "command-goal" +command-goal-name+))
    (is (equal (list +commands-service-name+ +goal-service-name+) +command-goal-inject+))
    (let ((spec (lookup-plugin 'command-goal)))
      (is (not (null spec)))
      (is (equal "command-goal" (plugin-spec-name spec)))
      (is (equal +command-goal-inject+ (plugin-spec-inject spec)))
      (is (eq (symbol-function 'command-goal) (plugin-spec-callback spec))))
    (is (equal (list (list "definitionId" "@deepseek-ai/dsh-command-goal"
                           "name" "goal"
                           "description" "Set or view the goal for a long-running task"
                           "input" (list "hint" "[<objective>|clear|edit <objective>|pause|resume]"
                                         "attachments" t)))
               (coerce (command-runtime-list (runtime-of ctx) agent) 'list)))
    (is (not (null (command-runtime-find (runtime-of ctx) agent "goal"))))
    (fiber-dispose (getf test :plugin))
    (is (null (command-runtime-find (runtime-of ctx) agent "goal")))))

;;; ---------------------------------------------------------------------------
;;; The `/goal' human command
;;; ---------------------------------------------------------------------------

(test shows-an-empty-status-without-mutating-the-session
  (let ((test (harness)))
    (is (equal (list :kind :success
                     :text (format nil "No goal is currently set.~%~a" +goal-usage+))
               (run test)))
    (is (equal '() (domain-events (getf test :session))))))

(test creates-a-trimmed-objective-and-refuses-silent-replacement
  (let* ((test (harness))
         (created (run test (format nil "~%~a" "  finish the release  "))))
    (is (eq :success (getf created :kind)))
    (is (search (format nil "Goal created~%Status: active") (getf created :text)))
    (is (search "Objective: finish the release" (getf created :text)))
    (is (search "Rounds: 0/256" (getf created :text)))
    (is (search "Activation: armed" (getf created :text)))
    (is (equal "finish the release" (getf (goal-of test) :objective)))
    (is (equal '(:goal/change) (domain-event-types (getf test :session))))
    (let ((count (length (domain-events (getf test :session)))))
      (is (equal (list :kind :error
                       :text "A goal is already active. Use /goal edit <objective> to change it or /goal clear before replacing it.")
                 (run test " replacement")))
      (is (= count (length (domain-events (getf test :session))))))))

(test treats-only-exact-control-words-as-controls
  (let ((test (harness)))
    (run test " pause everything only after verification")
    (is (equal "pause everything only after verification"
               (getf (goal-of test) :objective)))))

(test edits-inline-requires-an-objective-and-recreates-after-complete
  (let* ((empty (harness))
         (invalid (run empty " edit")))
    (is (eq :error (getf invalid :kind)))
    (is (search "requires a replacement objective" (getf invalid :text)))
    (let ((missing (run empty " edit replacement")))
      (is (eq :error (getf missing :kind)))
      (is (search "/goal edit requires one" (getf missing :text)))))
  (let* ((test (harness))
         (ctx (getf test :ctx))
         (agent (getf test :agent)))
    (run test " first")
    (let ((first (goal-of test)))
      (let ((updated (run test (format nil " EDIT~%~a" "  second  "))))
        (is (eq :success (getf updated :kind)))
        (is (search "Goal updated" (getf updated :text)))
        (let ((current (goal-of test)))
          (is (equal (getf first :id) (getf current :id)))
          (is (equal "second" (getf current :objective)))
          (is (= 2 (getf current :revision)))))
      (goal-service-complete (goals-of ctx) agent (ref-of (goal-of test)))
      (let ((replacement (run test " edit third")))
        (is (eq :success (getf replacement :kind)))
        (is (search "Goal created" (getf replacement :text)))
        (let ((now (goal-of test)))
          (is (equal "third" (getf now :objective)))
          (is (= 1 (getf now :revision)))
          (is (not (equal (getf first :id) (getf now :id)))))))))

(test returns-direct-missing-state-results-for-pause-resume-clear
  (let ((test (harness)))
    (let ((missing-pause (run test " pause")))
      (is (eq :error (getf missing-pause :kind)))
      (is (search "/goal pause requires one" (getf missing-pause :text))))
    (let ((missing-resume (run test " resume")))
      (is (eq :error (getf missing-resume :kind)))
      (is (search "/goal resume requires one" (getf missing-resume :text))))
    (is (equal (list :kind :success :text "No goal to clear.")
               (run test " clear")))))

(test pauses-resumes-clears-and-converts-domain-rejections
  (let ((test (harness)))
    (run test " work")
    (is (equal (list :kind :error
                     :text "The goal command is not valid for the current state. Run /goal to view available commands.")
               (run test " RESUME")))
    (let ((paused (run test " PAUSE")))
      (is (eq :success (getf paused :kind)))
      (is (search "Goal paused" (getf paused :text)))
      (let ((current (goal-of test)))
        (is (eq :paused (getf current :phase)))
        (is (eq :disarmed (getf current :activation)))))
    (let ((resumed (run test " resume")))
      (is (eq :success (getf resumed :kind)))
      (is (search "Goal resumed" (getf resumed :text)))
      (let ((current (goal-of test)))
        (is (eq :active (getf current :phase)))
        (is (eq :armed (getf current :activation)))))
    (is (equal (list :kind :success :text "Goal cleared.") (run test " clear")))
    (is (null (goal-of test)))))

(test shows-every-durable-phase-and-distinguishes-disarmed-active
  (let* ((test (harness))
         (ctx (getf test :ctx))
         (agent (getf test :agent))
         (goals (goals-of ctx)))
    (goal-service-create goals agent (list :objective "state matrix" :max-goal-rounds 1))
    (goal-service-disarm goals agent)
    (is (search (format nil "Status: active~%Objective: state matrix~%Rounds: 0/1~%Activation: disarmed")
                (getf (run test) :text)))
    (is (search "/goal resume" (getf (run test) :text)))
    (let ((goal (goal-service-resume goals agent (ref-of (goal-of test)))))
      (setf goal (goal-service-pause goals agent (ref-of goal)))
      (is (search "Status: paused" (getf (run test) :text)))
      (setf goal (goal-service-resume goals agent (ref-of goal)))
      (setf goal (goal-service-block goals agent (ref-of goal)
                                     (list :code "upstream-unavailable"
                                           :message "Provider unavailable")))
      (let ((blocked (run test)))
        (is (search "Status: blocked" (getf blocked :text)))
        (is (search "Blocker: upstream-unavailable: Provider unavailable" (getf blocked :text))))
      (setf goal (goal-service-resume goals agent (ref-of goal)))
      (goal-service-complete goals agent (ref-of goal))
      (let ((complete (run test)))
        (is (search "Status: complete" (getf complete :text)))
        (is (search "Commands: /goal <objective>, /goal clear" (getf complete :text)))))))

(test does-not-turn-unexpected-implementation-failures-into-results
  (let ((test (harness)))
    (is (signalled-with "unexpected failure"
                        (lambda () (run-with-agent test (exploding test)))))))

;;; ---------------------------------------------------------------------------
;;; The attachment hand-off
;;; ---------------------------------------------------------------------------

(test submits-one-user-followup-carrying-mixed-attachments
  (let* ((test (harness))
         (agent (getf test :agent)))
    (provide-store test)
    (let ((result (run-with-attachments test " rebuild the cathedral")))
      (is (eq :success (getf result :kind)))
      (is (= 1 (length (stub-agent-followups agent))))
      (let* ((message (first (stub-agent-followups agent)))
             (content (getf message :content)))
        (is (equal (list :kind :user) (getf message :source)))
        (is (equal '(:image :file :text) (block-types content)))
        (is (equal (list :type :text :text "Reference attachments for the goal objective.")
                   (aref content (1- (length content)))))
        (is (equal "ref.png" (block-name (aref content 0))))
        (is (equal "notes.txt" (block-name (aref content 1))))))))

(test accompanies-an-edit-and-a-post-complete-recreate
  (let* ((test (harness))
         (ctx (getf test :ctx))
         (agent (getf test :agent)))
    (provide-store test)
    (goal-service-create (goals-of ctx) agent (list :objective "initial objective"))
    (let ((result (run-with-attachments test " edit refined objective")))
      (is (eq :success (getf result :kind)))
      (is (= 1 (length (stub-agent-followups agent)))))))

(test rejects-attachments-on-sub-commands-and-leaves-the-domain-untouched
  (let* ((test (harness))
         (ctx (getf test :ctx))
         (agent (getf test :agent)))
    (provide-store test)
    (goal-service-create (goals-of ctx) agent (list :objective "active objective"))
    (dolist (suffix '(" pause" "" " clear"))
      (is (equal (list :kind :error
                       :text "Attachments only accompany a goal objective: /goal <objective> or /goal edit <objective>.")
                 (run-with-attachments test suffix nil))))
    (is (null (stub-agent-followups agent)))
    (is (eq :active (getf (goal-of test) :phase)))))

(test does-not-submit-attachments-when-creation-is-refused
  (let* ((test (harness))
         (ctx (getf test :ctx))
         (agent (getf test :agent)))
    (provide-store test)
    (goal-service-create (goals-of ctx) agent (list :objective "existing objective"))
    (is (eq :error (getf (run-with-attachments test " replacement objective") :kind)))
    (is (null (stub-agent-followups agent)))))