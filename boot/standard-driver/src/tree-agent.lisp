;;;; tree-agent.lisp --- the agent face rows (RH2.6 split from tree.lisp).

(in-package #:eikonal.harness.boot.standard-driver)

;;; ---------------------------------------------------------------------------
;;; The agent face
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +omitted-agent-rows+ '(("persona" . "the deployment persona section is owned by the host `system-prompt' row, which carries the same text; the preset's row shadows it per scope, and this driver mounts one preset at the root")
    ("delegation" . "cut: the standard profile does not compose delegation, and the workflow family mounts on its seam")
    ("tool-subagent-control" . "cut with the delegation group")
    ("tool-subagent-list-agents" . "cut with the delegation group")
    ("tool-subagent" . "cut with the delegation group")
    ("tool-subagent-fork" . "cut with the delegation group")
    ("tool-subagent-codex" . "cut with the delegation group")
    ("tool-subagent-claude-code" . "cut with the delegation group")
    ("workflow-ptc" . "cut with the delegation group")
    ("tool-workflow" . "cut with the delegation group")
    ("tool-ralph" . "cut with the delegation group")
    ("tool-plugin-manager" . "disabled: true in the preset itself")
    ("tool-pwsh" . "Windows only; this port does not target Windows"))
  :test #'equalp
  :documentation "Agent-face rows this driver does not mount, each with its reason.")

(alexandria:define-constant +agent-face-ids+ '("agent-instructions" "tool-bash" "tool-fs" "tool-fs-search" "tool-jobs"
    "skill-filesystem" "tool-skill" "command-goal" "tool-goal" "planning" "compaction"
    "tool-ask-user" "tool-todo" "tool-web" "present")
  :test #'equalp
  :documentation "The agent-face row ids, in mount order; `planning' and `compaction' are groups.")

(defparameter +persona-prefix+ +default-persona-prefix+
  "The default persona text the standard preset states for its own scope.

Kept as the public spelling; a tree can replace it through CONFIG's
`:PERSONA-PREFIX' (see PERSONA-PREFIX).")

(defun %row-provided-keys (row)
  "The service keys ROW publishes, read from its bundle's `:PROVIDE' spec.

The host face states each provider as `(native-key . consumer-key)' pairs; a bare
name publishes under itself, and `:ALL'/NIL state nothing extra.  A group row's
`:CONFIG' is its child-entry list, not a plugin config, so it publishes nothing."
  (when (getf row :group)
    (return-from %row-provided-keys '()))
  (when (getf row :publishes)
    (return-from %row-provided-keys (copy-list (getf row :publishes))))
  (let ((spec (getf (getf row :config) :provide)))
    (cond
      ((null spec) '())
      ((eq spec :all) '())
      ((listp spec)
       (loop for item in spec
             if (consp item) collect (cdr item)
             else collect item))
      (t (list spec)))))

(defgeneric agent-node-service-class (constructor)
  (:documentation
   "The service class an agent-face node CONSTRUCTOR builds.")
  (:method (constructor)
    (declare (ignore constructor))
    nil))

(defmacro define-agent-node (name (host config) service-class &body body)
  "Define NAME as an agent-face node constructor for SERVICE-CLASS.

The node's dependency names come from SERVICE-CLASS's
SERVICE-DEPENDENCY-NAMES metadata, so this definition is also the composition
metadata AGENT-FACE-DEPENDENCIES reads without instantiating anything."
  `(progn
     (defun ,name (,host ,config) ,@body)
     (defmethod agent-node-service-class ((constructor (eql ',name)))
       ',service-class)))

(defun agent-node-dependencies (constructor)
  "The dependency names CONSTRUCTOR's service class declares."
  (let ((service-class (agent-node-service-class constructor)))
    (and service-class
         (eikonal.harness.native.service:service-dependency-names service-class))))

(defun %agent-row-node-dependencies (row)
  "The dependencies of ROW's service nodes, read from their service classes."
  (when (getf row :group)
    (return-from %agent-row-node-dependencies nil))
  (let ((services (getf (getf row :config) :services)))
    (when (and services (typep services 'sequence) (not (stringp services)))
      (loop for item across services
            when (and (symbolp item) (not (keywordp item)))
              append (agent-node-dependencies item)))))

(defun agent-face-dependencies (config)
  "The services outside the preset that the preset's rows inject.

The agent face mounts as its own host tree, and the native loader settles one
tree at a time: a row that reads a service while the root tree is still mounting
would stay pending forever.  The preset row therefore states the union of its
children's injections, so the root tree (and any extra row a host appended)
settles before the preset's tree is created.  Names the preset itself provides
(`compaction', `tool-result-pruner') are filtered out: they would make the preset
row wait on itself."
  (let ((names '())
        (provided '()))
    (labels ((scan (rows)
               (dolist (row rows)
                 (dolist (name (append (getf row :inject)
                                       (%agent-row-node-dependencies row)))
                   (pushnew name names :test #'equal))
                 (dolist (key (%row-provided-keys row))
                   (pushnew key provided :test #'equal))
                 (when (getf row :group)
                   (scan (getf row :config))))))
      (scan (agent-rows config)))
    (set-difference (nreverse names) provided :test #'equal)))

(defmacro defpreset (name lambda-list &body body)
  "Define NAME as a preset declaration row over LAMBDA-LIST's configuration.

LAMBDA-LIST must be a one-variable list.  BODY starts with an optional docstring
followed by keyword options:

    :id STRING
    :plugins FORM
    :persona-config FORM
    [:row-id STRING] [:name FORM] [:description FORM] [:order FORM]

ID and ROW-ID (which defaults to `preset-<id>') must be non-empty string literals.
PLUGINS must evaluate to a list of agent-face rows; they are placed after the
generated persona row in the preset's plugin vector.  PERSONA-CONFIG is the
persona row's service config.  The expansion returns a function that answers the
preset's loader row, mounting AGENT-PRESET-INTEGRATION-SERVICE with the preset
definition as its config."
  (unless (and (symbolp name) (not (keywordp name)))
    (error "DEFPRESET: NAME must be a non-keyword symbol; got ~s" name))
  (unless (and (listp lambda-list)
               (= 1 (length lambda-list))
               (symbolp (first lambda-list)))
    (error "DEFPRESET: expected a one-variable lambda list; got ~s" lambda-list))
  (let ((docstring nil)
        (options '()))
    (when (and body (stringp (first body)))
      (setf docstring (pop body)))
    (unless (and (listp body) (evenp (length body)))
      (error "DEFPRESET: ~s options must be keyword/value pairs; got ~s" name body))
    (loop for (key value) on body by #'cddr
          do (unless (keywordp key)
               (error "DEFPRESET: ~s option name must be a keyword; got ~s" name key))
             (when (assoc key options)
               (error "DEFPRESET: ~s repeats option ~s" name key))
             (unless (member key '(:id :plugins :persona-config :row-id
                                   :name :description :order))
               (error "DEFPRESET: ~s has unknown option ~s" name key))
             (push (cons key value) options))
    (let* ((id (cdr (assoc :id options)))
           (plugins (cdr (assoc :plugins options)))
           (persona-config (cdr (assoc :persona-config options)))
           (row-id (cdr (assoc :row-id options)))
           (display-name (cdr (assoc :name options)))
           (description (cdr (assoc :description options)))
           (order (cdr (assoc :order options))))
      (unless (and (stringp id) (plusp (length id)))
        (error "DEFPRESET: ~s :ID must be a non-empty string literal; got ~s"
               name id))
      (unless (assoc :plugins options)
        (error "DEFPRESET: ~s requires :PLUGINS" name))
      (unless (assoc :persona-config options)
        (error "DEFPRESET: ~s requires :PERSONA-CONFIG" name))
      (when (and (assoc :row-id options)
                 (not (and (stringp row-id) (plusp (length row-id)))))
        (error "DEFPRESET: ~s :ROW-ID must be a non-empty string literal; got ~s"
               name row-id))
      (let ((resolved-row-id (if (assoc :row-id options)
                                 row-id
                                 (format nil "preset-~a" id))))
        `(defun ,name ,lambda-list
           ,@(when docstring (list docstring))
           (list
            (list
             :id ,resolved-row-id
             :name "native-context-plugin"
             :config
             (list
              :services (vector '%agent-preset-integration-service)
              :provide nil
              :config
              (list
               :id ,id
               ,@(when (assoc :name options) `(:name ,display-name))
               ,@(when (assoc :description options) `(:description ,description))
               ,@(when (assoc :order options) `(:order ,order))
               :plugins
               (coerce
                (append
                 (list
                  (list :id "persona"
                        :name "native-context-plugin"
                        :config
                        (list :services (vector '%persona-service)
                              :provide nil
                              :config ,persona-config)))
                 ,plugins)
                'vector))))))))))

(defpreset preset-rows (config)
  "The standard preset's declaration row.

0.2.1 folds the agent face into one `agent-preset' row: the face's rows become the
row's `config.plugins', and the persona text returns to the preset's own `persona'
row, which is what shadows the deployment default inside the preset's scope."
  ;; The plugin registers under its own symbol name, which is what the loader's
  ;; table lookup hyphenates.
  :id "standard"
  :order 1
  :persona-config (list :prefix (persona-prefix config))
  :plugins (agent-rows config))

;;; ---------------------------------------------------------------------------
;;; The native tool registry
;;; ---------------------------------------------------------------------------
;;; The `tools' row mounts TOOL-RUNTIME-SERVICE through its hosted rule.  Its prompt
;;; registry is required; its four capability seams are optional constructor
;;; arguments, and a composition that mounts none of them keeps the documented
;;; degrade.  The rule lives here because it is composition knowledge: the driver
;;; knows which rows provide the seams and the native service deliberately does
;;; not look them up.

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tools:tool-runtime-service (host config)
  :context host
  :system-prompt (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :configuration
  (eikonal.harness.native.tools:make-tool-runtime-config config)
  :ptc-runtime (eikonal.harness.native.host:host-service
                host eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+)
  :approval (eikonal.harness.native.host:host-service
             host eikonal.harness.native.user-approval:+approval-service-name+)
  :sandbox-policy (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
  :working-directory (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.working-directory:+working-directory-service-name+)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

;;; ---------------------------------------------------------------------------
;;; The native todo service
;;; ---------------------------------------------------------------------------
;;; The standard profile's `tool-todo' row mounts the native service through its
;;; hosted rule.  The rule lives here because it is composition knowledge: the
;;; driver knows which container provides the registry and the projection
;;; registry, and the native service deliberately does not.

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.web-search-deepseek:web-search-deepseek-service (host config)
  :context host
  :web (eikonal.harness.native.host:host-service
        host eikonal.harness.native.web:+web-service-name+)
  :credentials (eikonal.harness.native.host:host-service
                host eikonal.harness.native.credentials:+credentials-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :configuration
  (eikonal.harness.native.web-search-deepseek:make-web-search-deepseek-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.web-fetch-http:web-fetch-http-service (host config)
  :context host
  :web (eikonal.harness.native.host:host-service
        host eikonal.harness.native.web:+web-service-name+)
  :configuration
  (eikonal.harness.native.web-fetch-http:make-web-fetch-http-config config))

(defun host-subagent-services (host)
  "The SUBAGENT-SERVICES bundle HOST mounts, for the native delegation family.

A native service takes its collaborators as constructor arguments, so the tree
reads them here rather than leaving the seam to resolve services out of the
context.  An absent optional service is NIL, which is the seam's documented
degrade."
  (flet ((lookup (name)
           (eikonal.harness.native.host:host-service host name)))
    (eikonal.harness.native.subagent:make-subagent-services
     :settings (lookup 'eikonal.harness.native.settings:settings)
     :agents (lookup eikonal.harness.native.agent:+agents-service-name+)
     :sessions (lookup eikonal.harness.native.session:+sessions-service-name+)
     :tool-runtime (lookup eikonal.harness.native.tools:+tool-runtime-service-name+)
     :system-prompt (lookup eikonal.harness.native.system-prompt:+system-prompt-service-name+)
     :agent-presets (lookup eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)
     :permission-presets (lookup eikonal.harness.native.permission-presets:+permission-presets-service-name+)
     :sandbox-policy (lookup eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :approval (lookup eikonal.harness.native.user-approval:+approval-service-name+)
     :attachments (lookup eikonal.harness.native.attachment:+attachments-service-name+)
     :working-directory (lookup eikonal.harness.native.working-directory:+working-directory-service-name+)
     :persistence (lookup eikonal.harness.native.session-persistence:+session-persistence-service-name+)
     :session-query (lookup eikonal.harness.native.subagent:+session-query-service-name+)
     :projection-cache (lookup eikonal.harness.native.session-projection-cache:+session-projection-cache-service-name+)
     :projections (lookup eikonal.harness.native.session-projection:+session-projections-service-name+)
     :llm (lookup 'eikonal.harness.native.llm:llm)
     :jobs (lookup eikonal.harness.native.jobs:+jobs-service-name+))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.subagent:subagent-runtime (host config)
  :context host
  :services (host-subagent-services host)
  :configuration
  (eikonal.harness.native.subagent:make-subagent-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent:tool-subagent-service (host config)
  :context host
  :services (host-subagent-services host)
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :settings (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tool-subagent:+subagent-model-selection-service-name+)
  :configuration
  (eikonal.harness.native.tool-subagent:make-tool-subagent-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent:subagent-model-selection-config (host config)
  :context host
  :settings (eikonal.harness.native.host:host-service
             host 'eikonal.harness.native.settings:settings)
  :configuration
  (eikonal.harness.native.tool-subagent:make-subagent-model-selection-preference-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent-control:tool-subagent-control-service (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration
  (eikonal.harness.native.tool-subagent-control:make-tool-subagent-control-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-subagent-control:tool-subagent-list-agents-service (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :configuration
  (eikonal.harness.native.tool-subagent-control:make-tool-subagent-list-agents-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.subagent-fork-in-process:subagent-fork-in-process-service (host config)
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration
  (eikonal.harness.native.subagent-fork-in-process:make-subagent-fork-in-process-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.subagent-spawn-in-process:subagent-spawn-in-process-service (host config)
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration
  (eikonal.harness.native.subagent-spawn-in-process:make-subagent-spawn-in-process-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.user-approval:approval-service (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :system-prompt (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :configuration
  (eikonal.harness.native.user-approval:make-approval-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.timer:timer-service (host config)
  :context host)

;; The store takes no host service — the context that owns a session arrives as
;; an explicit argument to every entry point — so the rule names the class alone.
(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session:session-store (host config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-loop:agent-loop-service (host config)
  :context host
  :configuration
  (eikonal.harness.native.agent-loop:make-agent-loop-settings config)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :tool-runtime (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :system-prompt (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :settings (eikonal.harness.native.host:host-service
             host 'eikonal.harness.native.settings:settings)
  :persistence (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-persistence:+session-persistence-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions-service
    (host config)
  :context host)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent:agent-registry (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-preset-integration:agent-preset-integration-service
    (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-preset-registry:agent-presets-service (host config)
  :context host
  :configuration
  (eikonal.harness.native.agent-preset-registry:make-agent-preset-registry-config
   config)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.plan-mode:plan-mode-controller (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.system-prompt:system-prompt (host config)
  :context host
  :configuration
  (eikonal.harness.native.system-prompt:make-system-prompt-config config)
  :emit (eikonal.harness.native.host:emitter-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.permission-presets:permission-preset-service (host config)
  :context host
  :shell (eikonal.harness.native.host:host-service
          host eikonal.harness.native.shell:+shell-service-name+)
  :approval (eikonal.harness.native.host:host-service
             host eikonal.harness.native.user-approval:+approval-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :settings (eikonal.harness.native.host:host-service
             host 'eikonal.harness.native.settings:settings)
  :commands (eikonal.harness.native.host:host-service
             host 'eikonal.harness.native.commands:+commands-service-name+)
  :configuration
  (eikonal.harness.native.permission-presets:make-permission-presets-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.token-meter:token-meter-service (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :llm (eikonal.harness.native.host:host-service
        host 'eikonal.harness.native.llm:llm)
  :configuration
  (eikonal.harness.native.token-meter:make-token-meter-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-default-model:agent-default-model-service (host config)
  :context host
  :settings (eikonal.harness.native.host:host-service
             host 'eikonal.harness.native.settings:settings)
  :configuration
  (eikonal.harness.native.agent-default-model:make-selection-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.sandbox-policy:sandbox-policy (host config)
  :context host
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :system-prompt (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :configuration
  (eikonal.harness.native.sandbox-policy:make-sandbox-policy-config config))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :ptc-runtime)) host config)
  "The PTC runtime seam has no construction dependencies."
  (declare (ignore name host config))
  (eikonal.harness.native.ptc-runtime:make-ptc-runtime))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.goal:goal-service (host config)
  :context host
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :emit (eikonal.harness.native.host:emitter-capability host)
  :configuration
  (eikonal.harness.native.goal:make-goal-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.skill:skill-registry (host config)
  :context host
  :configuration
  (eikonal.harness.native.skill:make-skill-registry-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm:llm-runtime (host config)
  :context host
  :attachments (eikonal.harness.native.host:host-service
                host eikonal.harness.native.attachment:+attachments-service-name+)
  :filesystem (eikonal.harness.native.host:host-service
               host eikonal.harness.native.fs:+fs-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-persistence-jsonl:jsonl-session-persistence (host config)
  :context host
  :configuration
  (eikonal.harness.native.session-persistence-jsonl:make-jsonl-session-persistence-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm-deepseek:llm-deepseek-service (host config)
  :context host
  :configuration
  (eikonal.harness.native.llm-deepseek:make-llm-deepseek-config config)
  :fetch (getf config :fetch)
  :settings (eikonal.harness.native.host:host-service
             host 'eikonal.harness.native.settings:settings)
  :credentials (eikonal.harness.native.host:host-service
                host eikonal.harness.native.credentials:+credentials-service-name+)
  :extensions (eikonal.harness.native.host:host-service
               host 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions)
  :attachments (eikonal.harness.native.host:host-service
                host eikonal.harness.native.attachment:+attachments-service-name+)
  :fs (eikonal.harness.native.host:host-service
       host eikonal.harness.native.fs:+fs-service-name+))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :sandboxed-file-system)) host config)
  "The sandboxed filesystem composes a private base backend; the row's own config
is the base's, so the service resolves relative paths exactly as the ported
provider did."
  (declare (ignore name))
  (let ((config
          (eikonal.harness.native.fs-local:make-local-file-system-config config)))
    (eikonal.harness.native.fs-sandbox:make-sandboxed-file-system
     :base (make-instance 'eikonal.harness.native.fs-local:local-file-system
                          :name :fs-local-base
                          :config config)
     :sandbox-policy (eikonal.harness.native.host:host-service
                      host
                      eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :configuration config)))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.bash-sandbox:sandbox-bash-executor (host config)
  :subprocess (eikonal.harness.native.host:host-service
               host eikonal.harness.native.subprocess:+subprocess-service-name+)
  :sandbox (eikonal.harness.native.host:host-service
            host eikonal.harness.native.sandbox:+sandbox-service-name+)
  :sandbox-policy (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
  :configuration
  (eikonal.harness.native.bash-sandbox:make-bash-sandbox-executor-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.jobs-local:local-job-registry (host config)
  :configuration
  (eikonal.harness.native.jobs-local:make-jobs-local-config config)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :local-subprocess-runtime)) host config)
  "The local subprocess backend has no configuration."
  (declare (ignore name host config))
  (eikonal.harness.native.subprocess-local:make-local-subprocess-runtime))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.credentials-local:credentials-local-service (host config)
  :context host
  :configuration
  (eikonal.harness.native.credentials-local:make-credentials-local-config config))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :local-sandbox-provider)) host config)
  "The local sandbox provider needs only its configuration; it registers nothing
and confines through the seam generic."
  (declare (ignore name))
  (eikonal.harness.native.sandbox-local:make-local-sandbox-provider
   :configuration
   (eikonal.harness.native.sandbox-local:make-local-sandbox-provider-config
    config)))

(defmethod eikonal.harness.native.host:instantiate-hosted-service
    ((name (eql :settings-service)) host config)
  "The file-backed settings provider registers itself as `settings-service`, so
the row's service entry and the rule name are that key while the class is the file
provider."
  (declare (ignore name))
  (eikonal.harness.native.settings:make-settings-file-service
   :context host :configuration config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.web:web-runtime (host config)
  :context host
  :configuration
  (eikonal.harness.native.web:make-web-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.agent-instructions:agent-instructions-service (host config)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :filesystem (eikonal.harness.native.host:host-service
               host eikonal.harness.native.fs:+fs-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration
  (eikonal.harness.native.agent-instructions:make-agent-instructions-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.mcp-resources:mcp-resource-runtime-service (host config)
  :context host
  :services
  (list :tools
        (eikonal.harness.native.host:host-service
         host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts
        (eikonal.harness.native.host:host-service
         host eikonal.harness.native.system-prompt:+system-prompt-service-name+))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.skill-filesystem:skill-filesystem-service (host config)
  :context host
  :services
  (list :skills (eikonal.harness.native.host:host-service
                 host eikonal.harness.native.skill:+skills-service-name+)
        :fs (eikonal.harness.native.host:host-service
             host eikonal.harness.native.fs:+fs-service-name+)
        :on (eikonal.harness.native.host:listener-capability host)
        :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
                (lambda (control &rest arguments)
                  (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))
  :configuration
  (eikonal.harness.native.skill-filesystem:make-skill-filesystem-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.storage-domain:storage-domain-service (host config)
  :hub (eikonal.harness.native.host:host-service
        host eikonal.harness.native.storage-protocol:+storage-service-name+)
  :configuration
  (eikonal.harness.native.storage-domain:make-storage-domain-config config)
  :provide (lambda (key value) (eikonal.harness.native.host:context-provide host key value))
  :emit (eikonal.harness.native.host:emitter-capability host)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :log-error (let ((logger (eikonal.harness.native.host:context-logger host)))
               (lambda (control &rest arguments)
                 (apply #'eikonal.harness.native.host:logger-error logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.spill-local:local-spill-store (host config)
  :configuration
  (eikonal.harness.native.spill-local:make-local-spill-store-config config)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.user-questions:user-question-service (host config)
  :context host
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.spill-policy:spill-policy-service (host config)
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :spill-store (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.spill:+spill-store-service-name+)
        :llm (eikonal.harness.native.host:host-service
              host 'eikonal.harness.native.llm:llm)
        :attachments (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.attachment:+attachments-service-name+)
        :fs (eikonal.harness.native.host:host-service
             host eikonal.harness.native.fs:+fs-service-name+)
        :on (eikonal.harness.native.host:listener-capability host)
        :on-prepend (lambda (name handler)
                      (eikonal.harness.native.host:context-on host name handler :prepend t))
        :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
                (lambda (control &rest arguments)
                  (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))
  :configuration
  (eikonal.harness.native.spill-policy:make-spill-policy-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.goal-round-driver:goal-round-driver-service (host config)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :goals (eikonal.harness.native.host:host-service
          host eikonal.harness.native.goal:+goal-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :logger (eikonal.harness.native.host:context-logger host)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-feedback:session-feedback-service (host config)
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-feedback:command-feedback-service (host config)
  :context host
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.commands:+commands-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.workflow-ptc:workflow-ptc (host config)
  :configuration
  (eikonal.harness.native.workflow-ptc:make-workflow-ptc-config config)
  ;; The delegation family is optional: an engine with no subagent runtime still
  ;; mounts, and a deployment that supplies one gets the default child runner.
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :emitter (lambda (name &rest arguments)
             ;; The engine names an event with its wire string; an event listener
             ;; subscribes to the uppercase keyword, which is the conversion the
             ;; source's workflow-emit-event performed before ctx.emit.
             (apply #'eikonal.harness.native.host:context-parallel host
                    (intern (string-upcase name) :keyword)
                    arguments))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-workflow:tool-workflow-service (host config)
  :context host
  :services (list
             :tools (eikonal.harness.native.host:host-service
                     host eikonal.harness.native.tools:+tool-runtime-service-name+)
             :prompts (eikonal.harness.native.host:host-service
                       host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
             ;; The seam's own key constant, authored by the native workflow package.
             :engine (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.workflow:+workflow-engine-service-name+))
  :configuration
  (eikonal.harness.native.tool-workflow:make-tool-workflow-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-workflow-sequential:tool-workflow-sequential-service
    (host config)
  :context host
  :tools (eikonal.harness.native.host:host-service
          host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :subagents (eikonal.harness.native.host:host-service
              host eikonal.harness.native.subagent:+subagents-service-name+)
  :configuration
  (eikonal.harness.native.tool-workflow-sequential:make-tool-workflow-sequential-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.storage-json:storage-json-service (host config)
  :hub (eikonal.harness.native.host:host-service
        host eikonal.harness.native.storage-protocol:+storage-service-name+)
  :provide (lambda (key value) (eikonal.harness.native.host:context-provide host key value))
  :configuration
  (eikonal.harness.native.storage-json:make-storage-json-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.shell-env:shell-env-service (host config)
  :configuration
  (eikonal.harness.native.shell-env:make-shell-env-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-bash:tool-bash-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
        :shell (eikonal.harness.native.host:host-service
                host eikonal.harness.native.shell:+shell-service-name+)
        :shell-env (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.shell-env:+shell-env-service-name+)
        :sandbox-policy (eikonal.harness.native.host:host-service
                         host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
        :jobs (eikonal.harness.native.host:host-service
               host eikonal.harness.native.jobs:+jobs-service-name+)
        :approval (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.user-approval:+approval-service-name+))
  :configuration
  (eikonal.harness.native.tool-bash:make-tool-bash-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.commands:command-runtime-service (host config)
  :context host
  :attachments (lambda ()
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.attachment:+attachments-service-name+))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments))))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-fs-search:tool-fs-search-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
        :subprocess (eikonal.harness.native.host:host-service
                     host eikonal.harness.native.subprocess:+subprocess-service-name+)
        :spill (eikonal.harness.native.host:host-service
                host eikonal.harness.native.spill:+spill-store-service-name+))
  :configuration
  (eikonal.harness.native.tool-fs-search:make-tool-fs-search-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-fs:tool-fs-service (host config)
  :context host
  :services
  (list :tools (eikonal.harness.native.host:host-service
                host eikonal.harness.native.tools:+tool-runtime-service-name+)
        :prompts (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
        :fs (eikonal.harness.native.host:host-service
             host eikonal.harness.native.fs:+fs-service-name+)
        :working-directory (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.working-directory:+working-directory-service-name+)
        :attachments (eikonal.harness.native.host:host-service
                      host eikonal.harness.native.attachment:+attachments-service-name+)
        :sandbox-policy (eikonal.harness.native.host:host-service
                         host eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
        :approval (eikonal.harness.native.host:host-service
                   host eikonal.harness.native.user-approval:+approval-service-name+)
        :llm (eikonal.harness.native.host:host-service
              host 'eikonal.harness.native.llm:llm))
  :configuration
  (eikonal.harness.native.tool-fs:make-tool-fs-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-title:session-title-service (host config)
  :context host
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :on-prepend (lambda (name handler)
                (eikonal.harness.native.host:context-on host name handler :prepend t :global t))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration
  (eikonal.harness.native.session-title:make-session-title-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.compaction-image-offload:compaction-image-offload-service (host config)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :agents (eikonal.harness.native.host:host-service
           host eikonal.harness.native.agent:+agents-service-name+)
  :context host
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.compaction-tool-result-pruner:tool-result-pruner (host config)
  :estimate-message
  (let ((meter (eikonal.harness.native.host:host-service
                host eikonal.harness.native.compaction-basic:+token-meter-service-name+)))
    (lambda (message)
      (eikonal.harness.native.compaction-basic:token-meter-estimate-message
       meter message)))
  :configuration
  (eikonal.harness.native.compaction-tool-result-pruner:make-tool-result-pruner-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-projection:session-projection-registry (host config)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.compaction-basic:basic-compaction-engine (host config)
  :llm (eikonal.harness.native.host:host-service
        host 'eikonal.harness.native.llm:llm)
  :meter (eikonal.harness.native.host:host-service
          host eikonal.harness.native.compaction-basic:+token-meter-service-name+)
  :sessions (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session:+sessions-service-name+)
  :pruner (lambda ()
            (eikonal.harness.native.host:host-service
             host eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+))
  :on (eikonal.harness.native.host:listener-capability host)
  :on-prepend (lambda (name handler)
                (eikonal.harness.native.host:context-on host name handler :prepend t))
  :log (let ((logger (eikonal.harness.native.host:context-logger host)))
         (lambda (control &rest arguments)
           (apply #'eikonal.harness.native.host:logger-info logger control arguments)))
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :recover (lambda (payload)
             (eikonal.harness.native.host:context-waterfall
              host 'compaction/summary-error payload
              (lambda (&rest ignored)
                (declare (ignore ignored))
                nil)))
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.attachment-local:local-attachment-store (host config)
  :configuration
  (eikonal.harness.native.attachment-local:make-attachment-local-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.working-directory:working-directory-service (host config)
  :context host
  :filesystem (eikonal.harness.native.host:host-service
               host eikonal.harness.native.fs:+fs-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration
  (eikonal.harness.native.working-directory:make-working-directory-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-projection-cache:session-projection-cache-service (host config)
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :projections (eikonal.harness.native.host:host-service
                host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :facility (eikonal.harness.native.host:host-service
             host eikonal.harness.native.storage-domain:+storage-domain-service-name+)
  :on (eikonal.harness.native.host:listener-capability host)
  :warn (let ((logger (eikonal.harness.native.host:context-logger host)))
          (lambda (control &rest arguments)
            (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
  :configuration
  (eikonal.harness.native.session-projection-cache:make-session-projection-cache-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-log-deepseek:session-log-deepseek-service (host config)
  :context host
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :configuration
  (eikonal.harness.native.session-log-deepseek:make-session-log-deepseek-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-web:tool-web-service (host config)
  :context host
  :services (list :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+)
                  :web (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.web:+web-service-name+)
                  :prompts (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.system-prompt:+system-prompt-service-name+))
  :configuration
  (eikonal.harness.native.tool-web:make-tool-web-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-skill:tool-skill-service (host config)
  :context host
  :services (list :agents (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.agent:+agents-service-name+)
                  :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+)
                  :skills (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.skill:+skills-service-name+))
  :configuration
  (eikonal.harness.native.tool-skill:make-tool-skill-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-jobs:tool-jobs-service (host config)
  :context host
  :services (list :jobs (eikonal.harness.native.host:host-service
                         host eikonal.harness.native.jobs:+jobs-service-name+)
                  :prompts (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                  :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+))
  :configuration
  (eikonal.harness.native.tool-jobs:make-tool-jobs-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.session-title-first-prompt-llm:first-prompt-service (host config)
  :context host
  :configuration
  (eikonal.harness.native.session-title-first-prompt-llm:make-first-prompt-config
   config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.llm-retry:llm-retry-service (host config)
  :context host
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.session-projection:+session-projections-service-name+)
  :logger (eikonal.harness.native.host:context-logger host)
  :configuration config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-compact:command-compact-service (host config)
  :context host
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.commands:+commands-service-name+)
  :compaction (eikonal.harness.native.host:host-service
               host eikonal.harness.native.compaction:+compaction-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.persona:persona-service (host config)
  :context host
  :prompts (eikonal.harness.native.host:host-service
            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
  :configuration
  (eikonal.harness.native.persona:make-persona-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-present:present-tool-service (host config)
  :context host
  :services (list :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+)
                  :fs (eikonal.harness.native.host:host-service
                       host eikonal.harness.native.fs:+fs-service-name+)
                  :agents (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.agent:+agents-service-name+))
  :configuration
  (eikonal.harness.native.tool-present:make-tool-present-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-goal:goal-tool-service (host config)
  :context host
  :services (list :agents (eikonal.harness.native.host:host-service
                           host eikonal.harness.native.agent:+agents-service-name+)
                  :goal (eikonal.harness.native.host:host-service
                         host eikonal.harness.native.goal:+goal-service-name+)
                  :projections (eikonal.harness.native.host:host-service
                                host eikonal.harness.native.session-projection:+session-projections-service-name+)
                  :prompts (eikonal.harness.native.host:host-service
                            host eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                  :tools (eikonal.harness.native.host:host-service
                          host eikonal.harness.native.tools:+tool-runtime-service-name+))
  :configuration
  (eikonal.harness.native.tool-goal:make-tool-goal-config config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.command-goal:command-goal-service (host config)
  :context host
  :runtime (eikonal.harness.native.host:host-service
            host eikonal.harness.native.commands:+commands-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-ask-user:ask-user-tool-service (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :context host
  :questions (eikonal.harness.native.host:host-service
              host eikonal.harness.native.user-questions:+user-questions-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-working-directory:working-directory-tool (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :context host
  :directory (eikonal.harness.native.host:host-service
              host eikonal.harness.native.working-directory:+working-directory-service-name+)
  :configuration (eikonal.harness.native.tool-working-directory:make-working-directory-tool-config
                  config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.storage:storage-hub (host config))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.checkpoint-policy:checkpoint-policy (host config)
  :store (eikonal.harness.native.host:host-service
          host eikonal.harness.native.session:+sessions-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-executor:native-executor (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.repeat-tool-reminder:repeat-tool-reminder (host config)
  :on (eikonal.harness.native.host:listener-capability host)
  :config config)

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.timeout-policy:timeout-policy (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.fs-observation:fs-observation (host config)
  :on (eikonal.harness.native.host:listener-capability host))

(eikonal.harness.native.host:define-hosted-service
    eikonal.harness.native.tool-todo:todo-tool (host config)
  :registry (eikonal.harness.native.host:host-service
             host eikonal.harness.native.tools:+tool-runtime-service-name+)
  :projections (eikonal.harness.native.host:context-get
                (eikonal.harness.native.host:context-root host)
                eikonal.harness.native.session-projection:+session-projections-service-name+)
  :context host
  :configuration (eikonal.harness.native.tool-todo:make-todo-config config))

;;; ---------------------------------------------------------------------------
;;; The agent face's object graph (RH3.1)
;;; ---------------------------------------------------------------------------
;;;
;;; The face mounts in the preset's own host tree, so its rows can carry the same
;;; constructor form the host face uses.  A tool service is private (no consumer
;;; resolves it), so the constructor keeps the class keyword and the row keeps
;;; `:provide nil'.

(define-agent-node %agent-instructions-service (host config)
    eikonal.harness.native.agent-instructions:agent-instructions-service
  (make-instance 'eikonal.harness.native.agent-instructions:agent-instructions-service
                 :dependencies
                 (agent-node-dependencies '%agent-instructions-service)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :filesystem
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.fs:+fs-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))
                 :configuration
                 (eikonal.harness.native.agent-instructions:make-agent-instructions-config
                  config)))

(define-agent-node %tool-bash-service (host config)
    eikonal.harness.native.tool-bash:tool-bash-service
  (make-instance 'eikonal.harness.native.tool-bash:tool-bash-service
                 :dependencies (agent-node-dependencies '%tool-bash-service)
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                       :shell
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.shell:+shell-service-name+)
                       :shell-env
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.shell-env:+shell-env-service-name+)
                       :sandbox-policy
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                       :jobs
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.jobs:+jobs-service-name+)
                       :approval
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.user-approval:+approval-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-bash:make-tool-bash-config config)))

(define-agent-node %tool-fs-service (host config)
    eikonal.harness.native.tool-fs:tool-fs-service
  (make-instance 'eikonal.harness.native.tool-fs:tool-fs-service
                 :dependencies (agent-node-dependencies '%tool-fs-service)
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                       :fs
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.fs:+fs-service-name+)
                       :working-directory
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.working-directory:+working-directory-service-name+)
                       :attachments
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.attachment:+attachments-service-name+)
                       :sandbox-policy
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                       :approval
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.user-approval:+approval-service-name+)
                       :llm
                       (eikonal.harness.native.host:host-service
                        host 'eikonal.harness.native.llm:llm))
                 :configuration
                 (eikonal.harness.native.tool-fs:make-tool-fs-config config)))

(define-agent-node %tool-fs-search-service (host config)
    eikonal.harness.native.tool-fs-search:tool-fs-search-service
  (make-instance 'eikonal.harness.native.tool-fs-search:tool-fs-search-service
                 :dependencies (agent-node-dependencies '%tool-fs-search-service)
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                       :subprocess
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.subprocess:+subprocess-service-name+)
                       :spill
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.spill:+spill-store-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-fs-search:make-tool-fs-search-config
                  config)))

(define-agent-node %tool-jobs-service (host config)
    eikonal.harness.native.tool-jobs:tool-jobs-service
  (make-instance 'eikonal.harness.native.tool-jobs:tool-jobs-service
                 :dependencies (agent-node-dependencies '%tool-jobs-service)
                 :context host
                 :services
                 (list :jobs
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.jobs:+jobs-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                       :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-jobs:make-tool-jobs-config config)))

(define-agent-node %skill-filesystem-service (host config)
    eikonal.harness.native.skill-filesystem:skill-filesystem-service
  (make-instance 'eikonal.harness.native.skill-filesystem:skill-filesystem-service
                 :dependencies (agent-node-dependencies '%skill-filesystem-service)
                 :context host
                 :services
                 (list :skills
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.skill:+skills-service-name+)
                       :fs
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.fs:+fs-service-name+)
                       :on (eikonal.harness.native.host:listener-capability host)
                       :warn
                       (let ((logger (eikonal.harness.native.host:context-logger host)))
                         (lambda (control &rest arguments)
                           (apply #'eikonal.harness.native.host:logger-warn
                                  logger control arguments))))
                 :configuration
                 (eikonal.harness.native.skill-filesystem:make-skill-filesystem-config
                  config)))

(define-agent-node %tool-skill-service (host config)
    eikonal.harness.native.tool-skill:tool-skill-service
  (make-instance 'eikonal.harness.native.tool-skill:tool-skill-service
                 :dependencies (agent-node-dependencies '%tool-skill-service)
                 :context host
                 :services
                 (list :agents
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.agent:+agents-service-name+)
                       :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :skills
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.skill:+skills-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-skill:make-tool-skill-config config)))

(define-agent-node %command-goal-service (host config)
    eikonal.harness.native.command-goal:command-goal-service
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.command-goal:command-goal-service
                 :dependencies (agent-node-dependencies '%command-goal-service)
                 :context host
                 :runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.commands:+commands-service-name+)))

(define-agent-node %goal-tool-service (host config)
    eikonal.harness.native.tool-goal:goal-tool-service
  (make-instance 'eikonal.harness.native.tool-goal:goal-tool-service
                 :dependencies (agent-node-dependencies '%goal-tool-service)
                 :context host
                 :services
                 (list :agents
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.agent:+agents-service-name+)
                       :goal
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.goal:+goal-service-name+)
                       :projections
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.session-projection:+session-projections-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                       :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-goal:make-tool-goal-config config)))

(define-agent-node %persona-service (host config)
    eikonal.harness.native.persona:persona-service
  (make-instance 'eikonal.harness.native.persona:persona-service
                 :dependencies (agent-node-dependencies '%persona-service)
                 :context host
                 :prompts
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :configuration
                 (eikonal.harness.native.persona:make-persona-config config)))

(define-agent-node %plan-mode-controller (host config)
    eikonal.harness.native.plan-mode:plan-mode-controller
  (make-instance 'eikonal.harness.native.plan-mode:plan-mode-controller
                 :name eikonal.harness.native.plan-mode:+plan-mode-service-name+
                 :dependencies (agent-node-dependencies '%plan-mode-controller)
                 :context host
                 :tools
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :prompts
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :configuration config))

(define-agent-node %basic-compaction-engine (host config)
    eikonal.harness.native.compaction-basic:basic-compaction-engine
  (make-instance 'eikonal.harness.native.compaction-basic:basic-compaction-engine
                 :name eikonal.harness.native.compaction:+compaction-service-name+
                 :dependencies (agent-node-dependencies '%basic-compaction-engine)
                 :llm (eikonal.harness.native.host:host-service
                       host 'eikonal.harness.native.llm:llm)
                 :meter
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.compaction-basic:+token-meter-service-name+)
                 :sessions
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)
                 :pruner
                 (lambda ()
                   (eikonal.harness.native.host:host-service
                    host
                    eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+))
                 :on (eikonal.harness.native.host:listener-capability host)
                 :on-prepend
                 (lambda (name handler)
                   (eikonal.harness.native.host:context-on
                    host name handler :prepend t))
                 :log
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-info
                            logger control arguments)))
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))
                 :recover
                 (lambda (payload)
                   (eikonal.harness.native.host:context-waterfall
                    host 'compaction/summary-error payload
                    (lambda (&rest ignored)
                      (declare (ignore ignored))
                      nil)))
                 :configuration config))

(define-agent-node %command-compact-service (host config)
    eikonal.harness.native.command-compact:command-compact-service
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.command-compact:command-compact-service
                 :dependencies (agent-node-dependencies '%command-compact-service)
                 :context host
                 :runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.commands:+commands-service-name+)
                 :compaction
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.compaction:+compaction-service-name+)))

(define-agent-node %tool-result-pruner (host config)
    eikonal.harness.native.compaction-tool-result-pruner:tool-result-pruner
  (make-instance
   'eikonal.harness.native.compaction-tool-result-pruner:tool-result-pruner
   :dependencies (agent-node-dependencies '%tool-result-pruner)
   :name
   eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+
   :estimate-message
   (let ((meter (eikonal.harness.native.host:host-service
                 host
                 eikonal.harness.native.compaction-basic:+token-meter-service-name+)))
     (lambda (message)
       (eikonal.harness.native.compaction-basic:token-meter-estimate-message
        meter message)))
   :configuration
   (eikonal.harness.native.compaction-tool-result-pruner:make-tool-result-pruner-config
    config)))

(define-agent-node %ask-user-tool-service (host config)
    eikonal.harness.native.tool-ask-user:ask-user-tool-service
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.tool-ask-user:ask-user-tool-service
                 :dependencies (agent-node-dependencies '%ask-user-tool-service)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :context host
                 :questions
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.user-questions:+user-questions-service-name+)))

(define-agent-node %todo-tool (host config)
    eikonal.harness.native.tool-todo:todo-tool
  (make-instance 'eikonal.harness.native.tool-todo:todo-tool
                 :dependencies (agent-node-dependencies '%todo-tool)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :projections
                 (eikonal.harness.native.host:context-get
                  (eikonal.harness.native.host:context-root host)
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :configuration
                 (eikonal.harness.native.tool-todo:make-todo-config config)))

(define-agent-node %tool-web-service (host config)
    eikonal.harness.native.tool-web:tool-web-service
  (make-instance 'eikonal.harness.native.tool-web:tool-web-service
                 :dependencies (agent-node-dependencies '%tool-web-service)
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :web
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.web:+web-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-web:make-tool-web-config config)))

(define-agent-node %present-tool-service (host config)
    eikonal.harness.native.tool-present:present-tool-service
  (make-instance 'eikonal.harness.native.tool-present:present-tool-service
                 :dependencies (agent-node-dependencies '%present-tool-service)
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :fs
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.fs:+fs-service-name+)
                       :agents
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.agent:+agents-service-name+))
                 :configuration
                 (eikonal.harness.native.tool-present:make-tool-present-config
                  config)))

(defun %agent-preset-integration-service (host config)
  (make-instance
   'eikonal.harness.native.agent-preset-integration:agent-preset-integration-service
   :dependencies
   (let ((names (list
                 eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)))
     (dolist (name (agent-face-dependencies config))
       (pushnew name names :test #'equal))
     names)
   :context host
   :registry
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)
   :configuration
   (eikonal.harness.native.agent-preset-integration:make-agent-preset-config
    config)))

(defharness agent-rows (config)
  "The agent face's rows for CONFIG.

CONFIG is the resolved driver configuration.  The rows read exactly two deployment
policies from it — `:compaction-policy' and `:tool-result-pruner-policy' — and
pass each to its service as that row's `:config'; a deployment that states
neither gets the services' own defaults, exactly as upstream.  Those two are the only per-deployment values in the face today; any new
one belongs here rather than in a host patch, because the face is a separate
preset tree and id-patches do not reach into it."
  (:row "agent-instructions" %agent-instructions-service
        :provide nil
        :service-config (list :max-bytes 65536))
  (:row "tool-bash" %tool-bash-service :provide nil)
  (:row "tool-fs" %tool-fs-service :provide nil)
  (:row "tool-fs-search" %tool-fs-search-service
        :provide nil
        :service-config (list :sample-over-cap-glob-results nil))
  (:row "tool-jobs" %tool-jobs-service :provide nil)
  (:row "skill-filesystem" %skill-filesystem-service :provide nil)
  (:row "tool-skill" %tool-skill-service :provide nil)
  (:row "command-goal" %command-goal-service :provide nil)
  (:row "tool-goal" %goal-tool-service :provide nil)
  (:group "planning"
          (:isolate (list (cons +plan-mode-service-name+ t)))
          (:row "plan-mode" %plan-mode-controller
                :service-config (list :section +plan-mode-section+)
                :publishes (list eikonal.harness.native.plan-mode:+plan-mode-service-name+)))
  ;; The preset isolates compaction's services one realm per preset.  The
  ;; standard tree mounts one preset, but it lives under the host tree's root
  ;; realm alongside the agent face's scope, so the realms are what keep a
  ;; second mounted preset (or a host row) from colliding on these names.
  (:group "compaction"
          (:isolate (list (cons +compaction-service-name+ t)
                          (cons +tool-result-pruner-service-name+ t)))
          (:row "compaction-basic" %basic-compaction-engine
                ;; Deployment policy, absent by default: a host that
                ;; needs a tighter budget states it in the resolved
                ;; driver configuration (`:compaction-policy'), and the row
                ;; passes it to the engine.  Without the key the row
                ;; keeps the service's own defaults, exactly as upstream
                ;; does.
                :service-config (config-option config :compaction-policy)
                :publishes (list eikonal.harness.native.compaction:+compaction-service-name+))
          (:row "command-compact" %command-compact-service :provide nil)
          (:row "tool-result-pruner" %tool-result-pruner
                :service-config (config-option config :tool-result-pruner-policy)
                :publishes (list eikonal.harness.native.compaction-tool-result-pruner:+tool-result-pruner-service-name+)))
  (:row "tool-ask-user" %ask-user-tool-service :provide nil)
  ;; The `tool-todo' row: the native service mounted as a service bundle.
  ;; The tool registers itself with the registries; nothing needs the service
  ;; object from the surrounding tree, and a preset refuses services that are
  ;; not in an isolate realm.
  (:row "tool-todo" %todo-tool
        :provide nil
        :service-config (list :max-items 100
                              :allow-parallel-in-progress t))
  (:row "tool-web" %tool-web-service
        :provide nil
        :service-config (list :fetch t :search-timeout-ms 60000))
  (:row "present" %present-tool-service :provide nil))
