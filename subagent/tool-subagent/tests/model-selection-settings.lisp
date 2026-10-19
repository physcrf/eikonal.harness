;;;; model-selection-settings.lisp --- the opt-in preference and the enabled path
;;;;
;;;; Port of `model-selection-settings.spec.ts', plus the cases of
;;;; `tool-subagent.spec.ts' that only a model-selectable definition reaches: the
;;;; definition that offers selection, the discovery tool registered beside it, the
;;;; Session's recorded authority, a child's inheritance, and the standing
;;;; composition that installs one definition per composed Agent.

(in-package #:eikonal.harness.subagent.tool-subagent/tests)

(in-suite model-selection-suite)

(defparameter +test-routes+ (vector (make-allowed-model-route "p" "m"))
  "The one exact route the enabled cases authorize.")

(defun selection-service (fixture)
  "FIXTURE's mounted model-selection service."
  (cordis:context-get (tool-fixture-ctx fixture) +subagent-model-selection-service-name+))

;;; ---------------------------------------------------------------------------
;;; The preference itself
;;; ---------------------------------------------------------------------------

(test a-preference-no-definition-could-honour-is-refused
  (signals error (validate-subagent-model-selection (list :enabled t
                                                          :allowed-models (vector))))
  (signals error (validate-subagent-model-selection
                  (list :enabled t :allowed-models (vector (make-allowed-model-route "" "m")))))
  (signals error (validate-subagent-model-selection
                  (list :enabled t :allowed-models (vector (make-allowed-model-route "p" "m")
                                                           (make-allowed-model-route "p" "m")))))
  ;; Disabled with no routes is the shipped default, and a stated route list is
  ;; answered unchanged.
  (is (null (getf (validate-subagent-model-selection (list :enabled nil
                                                           :allowed-models (vector)))
                  :enabled)))
  (is (= 1 (length (getf (validate-subagent-model-selection
                          (list :enabled t :allowed-models +test-routes+))
                         :allowed-models)))))

(test a-mount-that-cannot-honour-its-preference-fails-loud
  (let ((ctx (cordis:make-context)))
    (mount-agent-loop-test-dependencies ctx)
    (let ((fiber (cordis:context-plugin ctx 'subagent-model-selection-config
                                        (list :enabled t))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (signals error (cordis:fiber-await fiber))
      (is (null (cordis:context-get ctx +subagent-model-selection-service-name+
                                    :strict nil))))))

(test the-service-owns-its-composition-entry-and-detaches-every-answer
  (with-tool-fixture (fixture :selection (list :enabled t :allowed-models +test-routes+))
    (let* ((service (selection-service fixture))
           (current (subagent-model-selection-current service)))
      (is (eq t (getf current :enabled)))
      (is (= 1 (length (getf current :allowed-models))))
      (is (string= "p" (allowed-model-route-provider (aref (getf current :allowed-models) 0))))
      ;; The answer shares no structure with the authoritative value.
      (setf (aref (getf current :allowed-models) 0) (make-allowed-model-route "x" "y"))
      (is (string= "p" (allowed-model-route-provider
                        (aref (getf (subagent-model-selection-current service)
                                    :allowed-models)
                              0)))))))

(test the-user-document-overrides-the-composition-entry
  (with-tool-fixture (fixture :selection (list :enabled nil :allowed-models (vector))
                              :selection-document (list :enabled t
                                                        :allowed-models +test-routes+))
    (let ((current (subagent-model-selection-current (selection-service fixture))))
      (is (eq t (getf current :enabled)))
      ;; The stored section is what the settings layer resolved, not the base.
      (is (= 1 (length (getf current :allowed-models))))))
  ;; And losing the settings provider falls back to the composition entry.
  (with-tool-fixture (fixture :selection (list :enabled t :allowed-models +test-routes+))
    (let ((current (subagent-model-selection-current (selection-service fixture))))
      (is (eq t (getf current :enabled))))))

;;; ---------------------------------------------------------------------------
;;; The enabled definition
;;; ---------------------------------------------------------------------------

(defun enabled-config ()
  "The composition every enabled case drives."
  (list :provider "spawn" :model-selection-settings t))

(test an-enabled-session-gets-selection-and-records-its-authority
  (with-tool-fixture (fixture :config (enabled-config)
                              :selection (list :enabled t :allowed-models +test-routes+))
    (let* ((ctx (tool-fixture-ctx fixture))
           (session (session-create "enabled-session")))
      (is (eq t (apply-tool-subagent ctx (tool-fixture-config fixture) session)))
      ;; The definition offers the selection fields, and the discovery tool is
      ;; registered beside it under the same authority.
      (let ((definition (registered-tool fixture "subagent")))
        (is (string= "string" (json-object-field (parameter-named definition "provider") "type")))
        (is (string= "string" (json-object-field (parameter-named definition "model") "type")))
        (is (string= "string"
                     (json-object-field (parameter-named definition "reasoning_effort") "type")))
        ;; The selection paragraph names this provider's own route defaults when it
        ;; has them, and the parent's route otherwise.
        (is (search "inherit compatible missing values from the parent Agent"
                    (json-object-field definition "description"))))
      (is (not (null (registered-tool fixture +list-subagent-models-name+))))
      ;; The decision is durable before the definition can reach a model request.
      (let ((recorded (subagent-model-selection-policy
                       (cordis:context-get ctx +session-projections-service-name+)
                       session)))
        (is (= 1 (length recorded)))
        (is (string= "p" (allowed-model-route-provider (aref recorded 0))))))))

(test a-session-whose-preference-is-off-keeps-the-fixed-route-definition
  (with-tool-fixture (fixture :config (enabled-config)
                              :selection (list :enabled nil :allowed-models (vector)))
    (let* ((ctx (tool-fixture-ctx fixture))
           (session (session-create "fixed-route-session")))
      (is (eq t (apply-tool-subagent ctx (tool-fixture-config fixture) session)))
      (let ((definition (registered-tool fixture "subagent")))
        (is (null (parameter-named definition "provider")))
        (is (null (parameter-named definition "model"))))
      ;; No selection means no discovery tool either.
      (is (null (registered-tool fixture +list-subagent-models-name+)))
      ;; And nothing was recorded for the Session.
      (is (null (subagent-model-selection-policy
                 (cordis:context-get ctx +session-projections-service-name+)
                 session))))))

(test a-child-session-inherits-the-authority-its-parent-was-given
  (with-tool-fixture (fixture :config (enabled-config)
                              :selection (list :enabled t :allowed-models +test-routes+))
    (let* ((ctx (tool-fixture-ctx fixture))
           (projections (cordis:context-get ctx +session-projections-service-name+))
           (parent (session-create "parent-session"))
           (child (session-create "child-session"
                                  :header (list :version +session-format-version+
                                                :id "child-session" :created-at 0
                                                :is-seeded nil
                                                :origin :subagent
                                                :parent-session "parent-session")))
           (original (symbol-function 'eikonal.harness.core.session:session-store-get)))
      ;; The parent's own definition captured its routes when it was composed.
      (session-projection-registry-register
       projections ctx subagent-model-selection-projection-definition)
      (record-subagent-model-selection projections parent +test-routes+)
      (unwind-protect
           (progn
             ;; The Session registry is what resolves the parent's live session;
             ;; a case states it directly rather than materializing a log.
             (setf (symbol-function 'eikonal.harness.core.session:session-store-get)
                   (lambda (store id)
                     (declare (ignore store))
                     (and (equal id "parent-session") parent)))
             (is (eq t (apply-tool-subagent ctx (tool-fixture-config fixture) child)))
             (let ((recorded (subagent-model-selection-policy projections child)))
               (is (= 1 (length recorded)))
               (is (string= "p" (allowed-model-route-provider (aref recorded 0))))))
        (setf (symbol-function 'eikonal.harness.core.session:session-store-get) original)))))

(test the-standing-composition-follows-the-agents-its-scope-composes
  (with-tool-fixture (fixture :config (enabled-config)
                              :selection (list :enabled t :allowed-models +test-routes+))
    (let* ((ctx (tool-fixture-ctx fixture))
           (tools (cordis:context-get ctx +tool-runtime-service-name+))
           (agents (cordis:context-get ctx +agents-service-name+))
           (composition (create-scope ctx :composition))
           (scoped (scope-ctx composition))
           (agent-scope (create-scope ctx :composed-agent :parent :composition))
           (agent-ctx (scope-ctx agent-scope)))
      ;; The composition is a scoped Context: the plugin's own injections are what
      ;; an install reaches, so it is mounted there rather than applied by hand.
      ;; No Agent is composed yet, so nothing owns a definition.
      (cordis:context-plugin scoped 'tool-subagent (tool-fixture-config fixture))
      (is (null (tool-runtime-get tools "subagent" :composed-agent)))
      (is (null (tool-runtime-get tools "subagent" :other-preset)))
      ;; A composition that owns an Agent's scope states that parentage: an
      ;; Agent's lifecycle events are routed by its own scope key, and this port's
      ;; scope chain is the explicit parent table rather than the context tree.
      ;; An Agent composed by this preset's scope gets its own definition...
      (let* ((agent (make-instance 'test-agent :id "composed"
                                                 :session (session-create "composed")
                                                 :ctx agent-ctx))
             (detach (progn
                       (eikonal.harness.core.scope:bind-scope-parent agent :composition)
                       (agent-registry-register agents scoped agent))))
        (is (not (null (tool-runtime-get tools "subagent" :composed-agent))))
        ;; ...and an Agent outside the composition scope does not.
        (let* ((outsider-scope (create-scope ctx :other-preset))
               (outsider (make-instance 'test-agent
                                        :id "outsider"
                                        :session (session-create "outsider")
                                        :ctx (scope-ctx outsider-scope))))
          (agent-registry-register agents scoped outsider)
          (is (null (tool-runtime-get tools "subagent" :other-preset))))
        ;; Disposal takes the definition with the Agent.
        (funcall detach)
        (is (null (tool-runtime-get tools "subagent" :composed-agent)))))))
