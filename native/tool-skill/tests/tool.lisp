;;;; tool.lisp --- the skill tool, its catalog, and the invocation gesture
;;;;
;;;; Ports the `dsh-tool-skill' and `user-explicit invocation injection' blocks
;;;; of the original's `tool-skill.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A mounted deployment replaces the spec's hand-built stub context
;;;;     The original mounts the plugin on a `Context' whose `tools', `skills',
;;;;     and `agents' are test doubles.  The port mounts the real registries and
;;;;     drives the real step boundary, which is the same composition the loop
;;;;     performs — see the suite's fixture note.
;;;;   Cases that need a framework mocker are not ported
;;;;     Four of the original's cases reach into a module mock: a provider whose
;;;;     `eventAt' read fails, a compaction that hides the durable message, a
;;;;     tool registration a spy replaces, and an incomplete observation toggled
;;;;     mid-step.  The port has no seam for those, so the arms they prove are
;;;;     covered by the durable cases below and by `tests/catalog.lisp', which
;;;;     reaches the same read and identity boundaries directly.
;;;;   The abort signal is checked on the way in, not raced
;;;;     The port's registries are synchronous, so a case arms the signal before
;;;;     the step and asserts the reason comes back, which is what the original
;;;;     proves by racing a controller against a pending promise.

(in-package #:eikonal.harness.native.tool-skill/tests)

(in-suite tool-skill-suite)

;;; ---------------------------------------------------------------------------
;;; Local helpers and fixtures
;;; ---------------------------------------------------------------------------

(defun additions (decision claimed-count)
  "The messages DECISION added beyond its first CLAIMED-COUNT, as a list."
  (let ((composed (getf decision :messages)))
    (loop for index from claimed-count below (length composed)
          collect (aref composed index))))

(defun skill-text (ctx name &key agent)
  "The rendered text one `skill' call for NAME answers."
  (result-text (call ctx +tool-name+ (list "name" name) :agent agent)))

(defun global-provider (ctx candidates)
  "Register a provider over CANDIDATES on CTX's global layer."
  (register-provider ctx (make-instance 'memory-provider :name "memory" :candidates candidates)))

(defun loaded-definition (ctx name agent)
  "NAME's loaded definition as AGENT's lookup resolves it, or NIL."
  (eikonal.harness.native.skill:skill-registry-get (skills-of ctx) name
                                      (list :scope agent :signal (make-abort-signal))))

;;; ---------------------------------------------------------------------------
;;; The tool
;;; ---------------------------------------------------------------------------

(test registers-the-skill-tool-and-removes-it-on-dispose
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-skill-registry ctx)
    (let ((fiber (mount-tool-skill ctx)))
      (is (not (null (tool-runtime-get (registry-of ctx) +tool-name+))))
      ;; The service's fiber owns the registration, so disposing it runs the
      ;; service's DEACTIVATE and removes the tool and both step listeners.
      (cordis:fiber-dispose fiber)
      (is (null (tool-runtime-get (registry-of ctx) +tool-name+))))))

(test loads-a-skill-for-the-calling-agent
  (let* ((ctx (mounted))
         (agent (test-agent "loader")))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo."
                                               :content "Follow these steps.")))
    (let ((text (skill-text ctx "demo-skill" :agent agent)))
      (is (search "<skill_content name=\"demo-skill\">" text))
      (is (search "Follow these steps." text))
      ;; The provider's own resources are named in the hint, because this skill
      ;; declares no base to resolve against.
      (is (search "Resources for this skill are managed by provider \"memory\"." text)))))

(test renders-a-declared-resource-base-for-a-loaded-skill
  (let* ((ctx (mounted))
         (agent (test-agent "resources")))
    (global-provider ctx
                     (vector (memory-skill "demo-skill" "Do the demo."
                                           :resource-base (make-skill-directory-base "/tmp/demo"))))
    (is (search "Base directory for this skill: /tmp/demo"
                (skill-text ctx "demo-skill" :agent agent)))))

(test refuses-an-invalid-unknown-or-model-disabled-name
  (let* ((ctx (mounted))
         (agent (test-agent "refusals")))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo.")
                                 (memory-skill "user-only-skill" "Human only"
                                               :model-invocable nil)))
    (flet ((failure (name)
             (let ((result (call ctx +tool-name+ (list "name" name) :agent agent)))
               (is (eq t (getf result :is-error)))
               (result-text result))))
      (is (search "invalid skill name" (failure "Bad_Name")))
      (is (search "is unknown or no longer available" (failure "missing-skill")))
      (is (search "is not available for model invocation" (failure "user-only-skill"))))))

(test checks-the-model-policy-before-any-provider-load
  (let* ((ctx (mounted))
         (agent (test-agent "policy-first"))
         (provider (make-instance 'memory-provider
                                  :name "memory"
                                  :candidates (vector (memory-skill "hidden-skill" "Hidden"
                                                                    :model-invocable nil)))))
    (register-provider ctx provider)
    (is (eq t (getf (call ctx +tool-name+ (list "name" "hidden-skill") :agent agent)
                    :is-error)))
    ;; The refusal happens on the summary, so the provider was never asked for a
    ;; body — which is the whole point of checking before loading.
    (is (zerop (memory-provider-get-calls provider)))
    ;; The skill is still registry-visible; only the model-facing surface is
    ;; closed.
    (is (not (null (loaded-definition ctx "hidden-skill" agent))))))

(test resolves-the-layered-registry-as-the-calling-agent-sees-it
  (let* ((ctx (mounted))
         (agent (test-agent "layered"))
         (preset (create-scope ctx (list :preset "tool-skill"))))
    (global-provider ctx (vector (memory-skill "global-skill" "Global")))
    (eikonal.harness.native.skill:skill-registry-register-provider
     (skills-of ctx) (scope-ctx preset)
     (lambda (control)
       (declare (ignore control))
       (make-instance 'memory-provider
                      :name "memory"
                      :candidates (vector (memory-skill "preset-skill" "Preset")))))
    (eikonal.harness.core.scope:bind-scope-parent agent (eikonal.harness.core.scope:scope-of (scope-ctx preset)))
    ;; The agent's own chain carries the preset layer, so it sees both.
    (is (search "global-skill body." (skill-text ctx "global-skill" :agent agent)))
    (is (search "preset-skill body." (skill-text ctx "preset-skill" :agent agent)))
    ;; An unscoped lookup resolves the global layer alone.
    (is (search "is unknown or no longer available" (skill-text ctx "preset-skill")))
    (scope-dispose preset)))

(test rejects-an-invalid-catalog-description-cap
  (is (signalled-with "catalogDescriptionMaxLength"
                      (lambda () (mounted (list :catalog-description-max-length 2))))))

;;; ---------------------------------------------------------------------------
;;; The durable catalog
;;; ---------------------------------------------------------------------------

(test injects-a-catalog-at-the-first-step-and-not-again-unchanged
  (let* ((ctx (mounted))
         (agent (test-agent "catalog")))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo.")
                                 (memory-skill "other-skill" "Do the other.")))
    (let ((first (inject-step ctx agent (vector (user-line "boundary probe")))))
      (is (= 1 (length (additions first 1))))
      (let ((catalog (first (additions first 1))))
        (is (eq :skill-catalog (message-source-kind (message-source catalog))))
        (is (search "- `demo-skill`: Do the demo." (catalog-text catalog)))
        (is (search "- `other-skill`: Do the other." (catalog-text catalog)))))
    ;; The second boundary reads the published catalog back and adds nothing.
    (is (null (additions (step-boundary ctx agent (vector (user-line "boundary probe"))) 1)))
    (is (= 1 (length (catalog-messages agent))))))

(test injects-a-replacement-when-the-catalog-grows-and-a-tombstone-when-it-empties
  (let* ((ctx (mounted))
         (agent (test-agent "replacement"))
         (provider (make-instance 'memory-provider
                                  :name "memory"
                                  :candidates (vector (memory-skill "first-skill" "First")))))
    (multiple-value-bind (dispose invalidate) (register-provider ctx provider)
      (declare (ignore dispose))
      (inject-step ctx agent (vector (user-line "one")))
      (is (= 1 (length (catalog-messages agent))))

      ;; One more skill, so the next boundary publishes a replacement rather than
      ;; appending a second catalog.  The catalog cache is keyed by revision, so
      ;; a change made in place has to be announced before the next read.
      (memory-provider-replace provider (vector (memory-skill "first-skill" "First")
                                                (memory-skill "second-skill" "Second")))
      (funcall invalidate)
      (let ((decision (inject-step ctx agent (vector (user-line "two")))))
        (is (= 1 (length (additions decision 1))))
        (is (search "This complete catalog replaces every earlier available-skills list"
                    (catalog-text (first (additions decision 1))))))
      (is (= 2 (length (catalog-messages agent))))

      ;; Nothing left, so the replacement is a tombstone that says so.
      (memory-provider-replace provider (vector))
      (funcall invalidate)
      (let ((decision (inject-step ctx agent (vector (user-line "three")))))
        (is (= 1 (length (additions decision 1))))
        (is (search "No skills are currently available through the `skill` tool."
                    (catalog-text (first (additions decision 1))))))
      (is (= 3 (length (catalog-messages agent)))))))


(test publishes-nothing-while-a-provider-observation-is-incomplete
  (let* ((ctx (mounted))
         (agent (test-agent "incomplete"))
         (provider (make-instance 'memory-provider
                                  :name "memory"
                                  :candidates (vector (memory-skill "first-skill" "First")))))
    (multiple-value-bind (dispose invalidate) (register-provider ctx provider)
      (declare (ignore dispose))
    (inject-step ctx agent (vector (user-line "one")))
    (is (= 1 (length (catalog-messages agent))))

    (setf (memory-provider-incomplete-p provider) t)
    (memory-provider-replace provider (vector (memory-skill "second-skill" "Second")))
    (funcall invalidate)
    ;; An incomplete observation is never published: a catalog built from it
    ;; would drop a skill the model still needs, so the last good one stands.
    (is (null (additions (step-boundary ctx agent (vector (user-line "two"))) 1)))
    (is (= 1 (length (catalog-messages agent)))))))

(test attaches-no-catalog-when-the-agent-cannot-see-the-skill-tool
  (let* ((ctx (mounted))
         (agent (test-agent "restricted"))
         (shadow (create-scope ctx (list :preset "shadow"))))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo.")))
    ;; A scoped registration under the same name shadows the shipped tool for
    ;; this agent's scope, so its catalog guidance must not be attached: the
    ;; identity test is exact, not a lookup of the tool's own name.
    (eikonal.harness.core.scope:bind-scope-parent agent (eikonal.harness.core.scope:scope-of (scope-ctx shadow)))
    (tool-runtime-register
     (registry-of ctx) (scope-ctx shadow)
     (define-tool
      (list :name +tool-name+
            :description "A scoped shadow"
            :parameters (list "name" (list "type" "string" "required" t
                                           "description" "The name."))
            :output (list :schema (list "type" "object" "additionalProperties" nil
                                        "properties" (list "name" (list "type" "string")))
                          :render (lambda (args value)
                                    (declare (ignore args value))
                                    (vector)))
            :execute (lambda (args exec) (declare (ignore args exec)) nil))))
    (is (null (additions (step-boundary ctx agent (vector (user-line "probe"))) 1)))
    (scope-dispose shadow)))

;;; ---------------------------------------------------------------------------
;;; The user-explicit invocation gesture
;;; ---------------------------------------------------------------------------

(test injects-a-user-invocable-skill-named-by-a-leading-gesture
  (let* ((ctx (mounted))
         (agent (test-agent "gesture")))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo."
                                               :content "Follow the demo steps.")))
    (let* ((claimed (vector (user-line "/demo-skill do the thing")))
           (decision (step-boundary ctx agent claimed))
           (added (additions decision 1)))
      ;; The catalog listener runs first and this gesture inserts after it, so
      ;; the material the model must act on is closest to its answer.
      (is (= 2 (length added)))
      (is (eq :skill-catalog (message-source-kind (message-source (first added)))))
      (let ((injected (second added)))
        (is (eq :skill-invocation (message-source-kind (message-source injected))))
        (is (equal "demo-skill" (getf (message-source injected) :name)))
        (is (eq :instructions (getf (message-source injected) :form)))
        (is (search "Follow the demo steps." (catalog-text injected)))
        (is (search "<skill_content name=\"demo-skill\">" (catalog-text injected)))))))

(test leaves-an-unknown-or-user-disabled-gesture-as-plain-prose
  (let* ((ctx (mounted))
         (agent (test-agent "prose")))
    (global-provider ctx (vector (memory-skill "model-only-skill" "Model only"
                                               :user-invocable nil)))
    (flet ((injections (text)
             (remove-if-not (lambda (message)
                              (eq :skill-invocation
                                  (message-source-kind (message-source message))))
                            (additions (step-boundary ctx agent (vector (user-line text))) 1))))
      (is (null (injections "/missing-skill")))
      (is (null (injections "/model-only-skill")))
      ;; A path and a fraction are not gestures either.
      (is (null (injections "look at /usr/bin")))
      (is (null (injections "the ratio 5/8 holds"))))))

(test passes-a-downstream-reject-through-untouched
  (let* ((ctx (mounted))
         (agent (test-agent "reject")))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo.")))
    (let ((decision (agent-dispatch-waterfall
                     (agent-events ctx agent)
                     'agent/pre-step
                     (list :messages (vector (user-line "/demo-skill"))
                           :turn 1 :step 1 :signal (make-abort-signal))
                     (lambda () (list :kind :reject :reason "blocked")))))
      (is (eq :reject (getf decision :kind)))
      (is (equal "blocked" (getf decision :reason))))))

(test rethrows-an-armed-signal-rather-than-publishing
  (let* ((ctx (mounted))
         (agent (test-agent "aborted"))
         (signal (make-abort-signal)))
    (global-provider ctx (vector (memory-skill "demo-skill" "Do the demo.")))
    (abort-signal-abort signal (make-condition 'simple-error :format-control "step aborted"))
    (is (signalled-with
         "step aborted"
         (lambda ()
           (agent-dispatch-waterfall
            (agent-events ctx agent)
            'agent/pre-step
            (list :messages (vector (user-line "probe"))
                  :turn 1 :step 1 :signal signal)
            (lambda () (list :kind :enter :messages (vector (user-line "probe"))))))))
    (is (null (catalog-messages agent)))))
