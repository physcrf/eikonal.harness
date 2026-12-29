;;;; index.lisp --- mount the native subagent family inside a test tree
;;;;
;;;; Each helper constructs the native service from explicit instances and mounts
;;;; it through NATIVE-CONTEXT-PLUGIN, providing the consumer-visible key a test's
;;;; `host-service' read and the production rows both resolve.  A fixture that used to
;;;; mount the service calls the matching helper instead.

(in-package #:eikonal.harness.test-support.subagent-testkit)

(defun optional-host-service (ctx name)
  "The service NAME reachable from CTX, or NIL when the fixture mounts none.

TEST SUPPORT ONLY: a production service takes its collaborators as constructor
arguments; a fixture has to bridge the tree it built by service name."
  (host-service ctx name))

(defun collect-subagent-services (ctx &key settings agents sessions tool-runtime
                                        system-prompt agent-presets permission-presets
                                        sandbox-policy approval attachments
                                        working-directory persistence session-query
                                        projection-cache projections llm jobs)
  "Collect the SUBAGENT-SERVICES bundle from what CTX already mounts.

Each keyword overrides the lookup for that member, so a case can supply its own
stub while the rest comes from the surrounding fixture."
  (flet ((pick (stated name)
           (if stated stated (optional-host-service ctx name))))
    (make-subagent-services
      :settings (pick settings 'eikonal.harness.native.settings:settings)
     :agents (pick agents eikonal.harness.native.agent:+agents-service-name+)
     :sessions (pick sessions eikonal.harness.native.session:+sessions-service-name+)
     :tool-runtime (pick tool-runtime
                         eikonal.harness.native.tools:+tool-runtime-service-name+)
     :system-prompt (pick system-prompt
                          eikonal.harness.native.system-prompt:+system-prompt-service-name+)
     :agent-presets (pick agent-presets
                          eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+)
     :permission-presets
     (pick permission-presets
           eikonal.harness.native.permission-presets:+permission-presets-service-name+)
     :sandbox-policy (pick sandbox-policy
                          eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :approval (pick approval
                     eikonal.harness.native.user-approval:+approval-service-name+)
     :attachments (pick attachments
                        eikonal.harness.native.attachment:+attachments-service-name+)
     :working-directory
     (pick working-directory
           eikonal.harness.native.working-directory:+working-directory-service-name+)
     :persistence (pick persistence
                        eikonal.harness.native.session-persistence:+session-persistence-service-name+)
      :session-query (pick session-query eikonal.harness.native.subagent:+session-query-service-name+)
     :projection-cache
     (pick projection-cache
           eikonal.harness.native.session-projection-cache:+session-projection-cache-service-name+)
     :projections (pick projections
                        eikonal.harness.native.session-projection:+session-projections-service-name+)
      :llm (pick llm 'eikonal.harness.native.llm:llm)
     :jobs (pick jobs eikonal.harness.native.jobs:+jobs-service-name+))))

(defun mount-native-subagent-runtime (ctx &key services configuration)
  "Mount the native subagent runtime over CTX and answer (VALUES SERVICE FIBER).

SERVICES defaults to everything CTX already mounts; CONFIGURATION is the row's
settings plist."
  (let ((service (make-subagent-runtime
                  :context ctx
                  :services (or services (collect-subagent-services ctx))
                  :configuration
                  (make-subagent-config (or configuration '())))))
    (values
     service
     (host:context-mount-bundle ctx (list service) :provide (list (cons (eikonal.harness.native.service:service-name service)
                                 +subagents-service-name+))))))

(defun mount-native-model-selection-config (ctx &key settings configuration)
  "Mount the Host model-selection preference over CTX and answer (VALUES SERVICE FIBER)."
  (let ((service (make-subagent-model-selection-config
                  :context ctx
                  :settings (or settings (optional-host-service ctx 'eikonal.harness.native.settings:settings))
                  :configuration
                  (make-subagent-model-selection-preference-config
                   (or configuration '())))))
    (values
     service
     (host:context-mount-bundle ctx (list service) :provide (list (cons (eikonal.harness.native.service:service-name service)
                                 +subagent-model-selection-service-name+))))))

(defun mount-native-tool-subagent
    (ctx &key services configuration settings tools subagents prompts)
  "Mount the native delegation tool over CTX and answer (VALUES SERVICE FIBER)."
  (let* ((services (or services (collect-subagent-services ctx)))
         (service (make-tool-subagent-service
                   :context ctx
                   :services services
                   :tools (or tools (eikonal.harness.native.subagent:subagent-services-tool-runtime services))
                   :subagents (or subagents
                                   (optional-host-service ctx +subagents-service-name+))
                   :prompts (or prompts
                                (eikonal.harness.native.subagent:subagent-services-system-prompt services))
                   :settings (or settings
                                 (optional-host-service ctx +subagent-model-selection-service-name+))
                   :configuration
                   (eikonal.harness.native.tool-subagent:make-tool-subagent-config
                    configuration))))
    (values
     service
     (host:context-mount-bundle ctx (list service) :provide nil))))

(defun mount-native-tool-subagent-control (ctx &key services configuration tools subagents)
  "Mount the native control tools over CTX and answer (VALUES SERVICE FIBER)."
  (let* ((services (or services (collect-subagent-services ctx)))
         (service (make-tool-subagent-control-service
                   :context ctx
                   :tools (or tools (eikonal.harness.native.subagent:subagent-services-tool-runtime services))
                   :subagents (or subagents
                                   (optional-host-service ctx +subagents-service-name+))
                   :configuration
                   (eikonal.harness.native.tool-subagent-control:make-tool-subagent-control-config
                    configuration))))
    (values
     service
     (host:context-mount-bundle ctx (list service) :provide nil))))

(defun mount-native-tool-subagent-list-agents
    (ctx &key services configuration tools subagents agents)
  "Mount the native `list_agents' discovery tool and answer (VALUES SERVICE FIBER)."
  (let* ((services (or services (collect-subagent-services ctx)))
         (service (make-tool-subagent-list-agents-service
                   :context ctx
                   :tools (or tools (eikonal.harness.native.subagent:subagent-services-tool-runtime services))
                   :subagents (or subagents
                                   (optional-host-service ctx +subagents-service-name+))
                   :agents (or agents
                               (eikonal.harness.native.subagent:subagent-services-agents services))
                   :configuration
                   (eikonal.harness.native.tool-subagent-control:make-tool-subagent-list-agents-config
                    configuration))))
    (values
     service
     (host:context-mount-bundle ctx (list service) :provide nil))))
