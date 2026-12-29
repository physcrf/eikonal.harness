;;;; tree-host.lisp --- the host face rows (RH2.6 split from tree.lisp).

(in-package #:eikonal.harness.boot.standard-driver)

;;; ---------------------------------------------------------------------------
;;; The host face
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +omitted-host-rows+ '(("tool-plugin-manager" . "disabled: true in the base tree, the web-app bundle, and the agent face; only the web UI's plugin manager enables it")
    ("plugin-manager" . "no Cordis plugin in this port (the service library was retired on 2026-11-07), and upstream's row is disabled without profileContext")
    ("hmr" . "no file watcher in this port; a development-time tool")
    ("typert" . "the typed-RPC chain has no client after the webui cut")
    ("typert-loader" . "the typed-RPC chain has no client after the webui cut")
    ("typert-gateway" . "the typed-RPC chain has no client after the webui cut")
    ("session-query-sqlite" . "its seam is not ported and the shipped configuration never opens SQLite")
    ("session-telemetry-otel" . "its seam is not ported and the OTel SDK has no counterpart here")
    ("plugin-package-inventory-deepseek" . "the contribution enumerates an npm package graph this port does not have")
    ("llm-pi-ai" . "an adapter for a provider SDK this port does not carry; llm-deepseek is the shipped route")
    ("skill-badge" . "disabled: true in the base tree")
    ("tool-bash" . "owned by the agent face (the web-app bundle disables the host row)")
    ("tool-jobs" . "owned by the agent face")
    ("tool-fs" . "owned by the agent face")
    ("tool-fs-search" . "owned by the agent face")
    ("agent-instructions" . "owned by the agent face")
    ("skill-filesystem" . "owned by the agent face")
    ("tool-skill" . "owned by the agent face")
    ("command-goal" . "owned by the agent face")
    ("tool-goal" . "owned by the agent face")
    ("plan-mode" . "owned by the agent face")
    ("compaction-basic" . "owned by the agent face")
    ("command-compact" . "owned by the agent face")
    ("tool-result-pruner" . "owned by the agent face")
    ("tool-todo" . "owned by the agent face")
    ("tool-web" . "owned by the agent face")
    ("tool-pwsh" . "Windows only; this port does not target Windows")
    ("pwsh-sandbox" . "Windows only; this port does not target Windows")
    ("tool-ralph" . "disabled: true in the base tree, and the Ralph loop belongs to the cut workflow family")
    ("subagent" . "cut: the standard profile does not compose delegation")
    ("subagent-spawn-in-process" . "cut with the delegation family")
    ("subagent-fork-in-process" . "cut with the delegation family")
    ("tool-subagent-control" . "cut with the delegation family")
    ("tool-subagent-list-agents" . "cut with the delegation family")
    ("tool-subagent" . "cut with the delegation family")
    ("tool-subagent-fork" . "cut with the delegation family")
    ("workflow-ptc" . "cut by the standard profile; mountable as a row together with tool-workflow and the delegation family")
    ("tool-workflow" . "cut with the workflow family; mountable beside workflow-ptc"))
  :test #'equalp
  :documentation "Base-tree rows this driver does not mount, each with its reason.

The first group is unported or inapplicable here, the second belongs to the agent
face instead (the mode bundle disables the host row), and the third is cut by the
standard profile's reduction.")

(alexandria:define-constant +host-face-ids+ '("timer" "llm" "deepseek-llm-api-extensions" "agent" "session" "session-projection"
    "storage" "storage-json" "storage-domain" "subprocess" "sandbox" "sandbox-policy"
    "bash-sandbox" "approval" "permission" "shell-env" "settings" "credentials"
    "session-persistence-jsonl" "attachment-local" "session-log-deepseek"
    "session-title" "session-title-llm" "user-questions" "agent-default-model" "jobs"
    "llm-retry"
    "session-projection-cache" "fs-observation-policy" "fs-sandbox"
    "working-directory" "tool-working-directory" "skill" "commands"
    "command-feedback" "goal" "goal-round-driver" "token-meter" "image-offload"
    "session-checkpoint-policy" "spill-local" "spill-policy" "timeout-policy" "repeat-tool-reminder"
    "ptc-runtime" "web" "web-search-deepseek" "web-fetch-http" "mcp-resources"
    "agent-presets" "tools" "tool-executor-native"
    "system-prompt" "llm-deepseek" "agent-loop")
  :test #'equalp
  :documentation "The host-face row ids, in mount order.

Providers precede the consumers that inject them, which is also the order the
minimal driver's tree records: the registries and stores first, then the services
over them, then the tools and the loop.")

;;; ---------------------------------------------------------------------------
;;; The host face's object graph (RH3.1)
;;; ---------------------------------------------------------------------------
;;;
;;; A host row may name a constructor instead of a hosted-rule keyword.  The
;;; function calls the service constructor with its dependencies already resolved
;;; as objects and the loader mounts the result, so the row no longer maps a
;;; native key onto a consumer key: the constructor states the public service
;;; name and the default publish is correct.
;;;
;;; The agent face keeps its keyword rules for now; the two faces are different
;;; host trees and migrate independently.

(defun %timer-service (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.timer:timer-service
                 :name eikonal.harness.native.timer:+timer-service-name+
                 :context host))

(defun %llm-runtime (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.llm:llm-runtime
                 :name 'eikonal.harness.native.llm:llm
                 :context host
                 :attachments
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.attachment:+attachments-service-name+)
                 :filesystem
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.fs:+fs-service-name+)))

(defun %deepseek-llm-api-extensions (host config)
  (declare (ignore config))
  (make-instance
   'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions-service
   :name 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions
   :context host))

(defun %agent-registry (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.agent:agent-registry
                 :name eikonal.harness.native.agent:+agents-service-name+
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %session-store (host config)
  (declare (ignore host config))
  (make-instance 'eikonal.harness.native.session:session-store
                 :name eikonal.harness.native.session:+sessions-service-name+))

(defun %session-projections (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.session-projection:session-projection-registry
                 :name
                 eikonal.harness.native.session-projection:+session-projections-service-name+
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %local-subprocess-runtime (host config)
  (declare (ignore host config))
  (eikonal.harness.native.subprocess-local:make-local-subprocess-runtime
   :name eikonal.harness.native.subprocess:+subprocess-service-name+))

(defun %storage-hub (host config)
  (declare (ignore host config))
  (make-instance 'eikonal.harness.native.storage:storage-hub
                 :name
                 eikonal.harness.native.storage-protocol:+storage-service-name+))

(defun %storage-json-service (host config)
  (make-instance 'eikonal.harness.native.storage-json:storage-json-service
                 :dependencies
                 (list eikonal.harness.native.storage-protocol:+storage-service-name+)
                 :hub
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.storage-protocol:+storage-service-name+)
                 :provide
                 (lambda (key value)
                   (eikonal.harness.native.host:context-provide host key value))
                 :configuration
                 (eikonal.harness.native.storage-json:make-storage-json-config
                  config)))

(defun %storage-domain-service (host config)
  (make-instance 'eikonal.harness.native.storage-domain:storage-domain-service
                 :dependencies
                 (list eikonal.harness.native.storage-protocol:+storage-service-name+
                       (eikonal.harness.native.storage-protocol:storage-backend-service-key
                        "json"))
                 :hub
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.storage-protocol:+storage-service-name+)
                 :configuration
                 (eikonal.harness.native.storage-domain:make-storage-domain-config
                  config)
                 :provide
                 (lambda (key value)
                   (eikonal.harness.native.host:context-provide host key value))
                 :emit (eikonal.harness.native.host:emitter-capability host)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))
                 :log-error
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-error
                            logger control arguments)))))

(defun %local-sandbox-provider (host config)
  (declare (ignore host))
  (eikonal.harness.native.sandbox-local:make-local-sandbox-provider
   :name eikonal.harness.native.sandbox:+sandbox-service-name+
   :configuration
   (eikonal.harness.native.sandbox-local:make-local-sandbox-provider-config
    config)))

(defun %sandbox-policy (host config)
  (make-instance 'eikonal.harness.native.sandbox-policy:sandbox-policy
                 :name
                 eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :configuration
                 (eikonal.harness.native.sandbox-policy:make-sandbox-policy-config
                  config)))

(defun %sandbox-bash-executor (host config)
  (make-instance 'eikonal.harness.native.bash-sandbox:sandbox-bash-executor
                 :name eikonal.harness.native.shell:+shell-service-name+
                 :dependencies
                 (list eikonal.harness.native.subprocess:+subprocess-service-name+
                       eikonal.harness.native.sandbox:+sandbox-service-name+
                       eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                 :subprocess
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.subprocess:+subprocess-service-name+)
                 :sandbox
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.sandbox:+sandbox-service-name+)
                 :sandbox-policy
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                 :configuration
                 (eikonal.harness.native.bash-sandbox:make-bash-sandbox-executor-config
                  config)))

(defun %approval-service (host config)
  (make-instance 'eikonal.harness.native.user-approval:approval-service
                 :name eikonal.harness.native.user-approval:+approval-service-name+
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+
                       eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :context host
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :configuration
                 (eikonal.harness.native.user-approval:make-approval-config
                  config)))

(defun %shell-env-service (host config)
  (declare (ignore host))
  (make-instance 'eikonal.harness.native.shell-env:shell-env-service
                 :name eikonal.harness.native.shell-env:+shell-env-service-name+
                 :configuration
                 (eikonal.harness.native.shell-env:make-shell-env-config config)))

(defun %credentials-local-service (host config)
  (make-instance 'eikonal.harness.native.credentials-local:credentials-local-service
                 :name eikonal.harness.native.credentials:+credentials-service-name+
                 :context host
                 :configuration
                 (eikonal.harness.native.credentials-local:make-credentials-local-config
                  config)))

(defun %jsonl-session-persistence (host config)
  (make-instance
   'eikonal.harness.native.session-persistence-jsonl:jsonl-session-persistence
   :name eikonal.harness.native.session-persistence:+session-persistence-service-name+
   :context host
   :configuration
   (eikonal.harness.native.session-persistence-jsonl:make-jsonl-session-persistence-config
    config)))

(defun %local-attachment-store (host config)
  (declare (ignore host))
  (make-instance 'eikonal.harness.native.attachment-local:local-attachment-store
                 :name eikonal.harness.native.attachment:+attachments-service-name+
                 :configuration
                 (eikonal.harness.native.attachment-local:make-attachment-local-config
                  config)))

(defun %session-log-deepseek-service (host config)
  (make-instance
   'eikonal.harness.native.session-log-deepseek:session-log-deepseek-service
   :dependencies
   (list 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions
         eikonal.harness.native.session:+sessions-service-name+)
   :context host
   :store
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.session:+sessions-service-name+)
   :configuration
   (eikonal.harness.native.session-log-deepseek:make-session-log-deepseek-config
    config)))

(defun %user-question-service (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.user-questions:user-question-service
                 :name eikonal.harness.native.user-questions:+user-questions-service-name+
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+)
                 :context host
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)))

(defun %agent-default-model-service (host config)
  (make-instance
   'eikonal.harness.native.agent-default-model:agent-default-model-service
   :dependencies
   (list 'eikonal.harness.native.settings:settings)
   :name eikonal.harness.native.agent-default-model:+default-model-service-name+
   :context host
   :settings
   (eikonal.harness.native.host:host-service
    host 'eikonal.harness.native.settings:settings)
   :configuration
   (eikonal.harness.native.agent-default-model:make-selection-config config)))

(defun %local-job-registry (host config)
  (make-instance 'eikonal.harness.native.jobs-local:local-job-registry
                 :name eikonal.harness.native.jobs:+jobs-service-name+
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+)
                 :configuration
                 (eikonal.harness.native.jobs-local:make-jobs-local-config config)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))))

(defun %first-prompt-service (host config)
  (make-instance
   'eikonal.harness.native.session-title-first-prompt-llm:first-prompt-service
   :dependencies
   (list eikonal.harness.native.session-title:+session-title-service-name+
         'eikonal.harness.native.llm:llm
         eikonal.harness.native.session:+sessions-service-name+)
   :context host
   :configuration
   (eikonal.harness.native.session-title-first-prompt-llm:make-first-prompt-config
    config)))

(defun %llm-retry-service (host config)
  (make-instance 'eikonal.harness.native.llm-retry:llm-retry-service
                 :context host
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :logger (eikonal.harness.native.host:context-logger host)
                 :configuration config))

(defun %session-projection-cache-service (host config)
  (make-instance
   'eikonal.harness.native.session-projection-cache:session-projection-cache-service
   :dependencies
   (list eikonal.harness.native.storage-domain:+storage-domain-service-name+
         eikonal.harness.native.session-projection:+session-projections-service-name+
         eikonal.harness.native.session:+sessions-service-name+)
   :name
   eikonal.harness.native.session-projection-cache:+session-projection-cache-service-name+
   :store
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.session:+sessions-service-name+)
   :projections
   (eikonal.harness.native.host:host-service
    host
    eikonal.harness.native.session-projection:+session-projections-service-name+)
   :facility
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.storage-domain:+storage-domain-service-name+)
   :on (eikonal.harness.native.host:listener-capability host)
   :warn
   (let ((logger (eikonal.harness.native.host:context-logger host)))
     (lambda (control &rest arguments)
       (apply #'eikonal.harness.native.host:logger-warn logger control arguments)))
   :configuration
   (eikonal.harness.native.session-projection-cache:make-session-projection-cache-config
    config)))

(defun %fs-observation (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.fs-observation:fs-observation
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %sandboxed-file-system (host config)
  (let ((config
          (eikonal.harness.native.fs-local:make-local-file-system-config config)))
    (eikonal.harness.native.fs-sandbox:make-sandboxed-file-system
     :dependencies
     (list eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :name eikonal.harness.native.fs:+fs-service-name+
     :base (make-instance 'eikonal.harness.native.fs-local:local-file-system
                          :name :fs-local-base
                          :config config)
     :sandbox-policy
     (eikonal.harness.native.host:host-service
      host
      eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
     :configuration config)))

(defun %working-directory-service (host config)
  (make-instance 'eikonal.harness.native.working-directory:working-directory-service
                 :dependencies
                 (list eikonal.harness.native.fs:+fs-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+
                       eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :name
                 eikonal.harness.native.working-directory:+working-directory-service-name+
                 :context host
                 :filesystem
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.fs:+fs-service-name+)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :prompts
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))
                 :configuration
                 (eikonal.harness.native.working-directory:make-working-directory-config
                  config)))

(defun %working-directory-tool (host config)
  (make-instance 'eikonal.harness.native.tool-working-directory:working-directory-tool
                 :dependencies
                 (list eikonal.harness.native.tools:+tool-runtime-service-name+
                       eikonal.harness.native.working-directory:+working-directory-service-name+)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :context host
                 :directory
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.working-directory:+working-directory-service-name+)
                 :configuration
                 (eikonal.harness.native.tool-working-directory:make-working-directory-tool-config
                  config)))

(defun %settings-service (host config)
  (eikonal.harness.native.settings:make-settings-file-service
   :name 'eikonal.harness.native.settings:settings
   :context host
   :configuration config))

(defun %skill-registry (host config)
  (make-instance 'eikonal.harness.native.skill:skill-registry
                 :name eikonal.harness.native.skill:+skills-service-name+
                 :context host
                 :configuration
                 (eikonal.harness.native.skill:make-skill-registry-config
                  config)))

(defun %command-runtime-service (host config)
  (make-instance 'eikonal.harness.native.commands:command-runtime-service
                 :name eikonal.harness.native.commands:+commands-service-name+
                 :context host
                 :attachments
                 (lambda ()
                   (eikonal.harness.native.host:host-service
                    host eikonal.harness.native.attachment:+attachments-service-name+))
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))))

(defun %goal-service (host config)
  (make-instance 'eikonal.harness.native.goal:goal-service
                 :name eikonal.harness.native.goal:+goal-service-name+
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)
                 :emit (eikonal.harness.native.host:emitter-capability host)
                 :configuration
                 (eikonal.harness.native.goal:make-goal-config config)))

(defun %goal-round-driver-service (host config)
  (make-instance 'eikonal.harness.native.goal-round-driver:goal-round-driver-service
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+
                       eikonal.harness.native.goal:+goal-service-name+
                       eikonal.harness.native.session:+sessions-service-name+)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :goals
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.goal:+goal-service-name+)
                 :sessions
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)
                 :logger (eikonal.harness.native.host:context-logger host)
                 :configuration config))

(defun %token-meter-service (host config)
  (make-instance 'eikonal.harness.native.token-meter:token-meter-service
                 :name eikonal.harness.native.token-meter:+token-meter-service-name+
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :registry
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :llm (eikonal.harness.native.host:host-service
                       host 'eikonal.harness.native.llm:llm)
                 :configuration
                 (eikonal.harness.native.token-meter:make-token-meter-config config)))

(defun %checkpoint-policy (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.checkpoint-policy:checkpoint-policy
                 :dependencies
                 (list 'eikonal.harness.native.llm:llm
                       eikonal.harness.native.session-persistence:+session-persistence-service-name+
                       eikonal.harness.native.session:+sessions-service-name+
                       eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :store
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %local-spill-store (host config)
  (make-instance 'eikonal.harness.native.spill-local:local-spill-store
                 :name eikonal.harness.native.spill:+spill-store-service-name+
                 :configuration
                 (eikonal.harness.native.spill-local:make-local-spill-store-config
                  config)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))))

(defun %timeout-policy (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.timeout-policy:timeout-policy
                 :dependencies
                 (list eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)))

(defun %repeat-tool-reminder (host config)
  (make-instance 'eikonal.harness.native.repeat-tool-reminder:repeat-tool-reminder
                 :on (eikonal.harness.native.host:listener-capability host)
                 :config config))

(defun %session-title-service (host config)
  (make-instance 'eikonal.harness.native.session-title:session-title-service
                 :name eikonal.harness.native.session-title:+session-title-service-name+
                 :dependencies
                 (list eikonal.harness.native.session:+sessions-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+
                       eikonal.harness.native.agent:+agents-service-name+)
                 :context host
                 :store
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :on (eikonal.harness.native.host:listener-capability host)
                 :on-prepend
                 (lambda (name handler)
                   (eikonal.harness.native.host:context-on
                    host name handler :prepend t :global t))
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))
                 :configuration
                 (eikonal.harness.native.session-title:make-session-title-config
                  config)))

(defun %session-feedback-service (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.command-feedback:session-feedback-service
                 :dependencies
                 (list eikonal.harness.native.session:+sessions-service-name+)
                 :store
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)))

(defun %command-feedback-service (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.command-feedback:command-feedback-service
                 :dependencies
                 (list eikonal.harness.native.commands:+commands-service-name+)
                 :context host
                 :runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.commands:+commands-service-name+)))

(defun %compaction-image-offload-service (host config)
  (declare (ignore config))
  (make-instance
   'eikonal.harness.native.compaction-image-offload:compaction-image-offload-service
   :dependencies
   (list eikonal.harness.native.agent:+agents-service-name+
         eikonal.harness.native.session:+sessions-service-name+)
   :sessions
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.session:+sessions-service-name+)
   :agents
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.agent:+agents-service-name+)
   :context host
   :on (eikonal.harness.native.host:listener-capability host)))

(defun %spill-policy-service (host config)
  (make-instance 'eikonal.harness.native.spill-policy:spill-policy-service
                 :dependencies
                 (list eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :spill-store
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.spill:+spill-store-service-name+)
                       :llm
                       (eikonal.harness.native.host:host-service
                        host 'eikonal.harness.native.llm:llm)
                       :attachments
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.attachment:+attachments-service-name+)
                       :fs
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.fs:+fs-service-name+)
                       :on (eikonal.harness.native.host:listener-capability host)
                       :on-prepend
                       (lambda (name handler)
                         (eikonal.harness.native.host:context-on
                          host name handler :prepend t))
                       :warn
                       (let ((logger (eikonal.harness.native.host:context-logger host)))
                       (lambda (control &rest arguments)
                         (apply #'eikonal.harness.native.host:logger-warn
                                logger control arguments))))
                 :configuration
                 (eikonal.harness.native.spill-policy:make-spill-policy-config
                  config)))

(defun %ptc-runtime (host config)
  (declare (ignore host config))
  (eikonal.harness.native.ptc-runtime:make-ptc-runtime
   :name eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+))

(defun %web-runtime (host config)
  (make-instance 'eikonal.harness.native.web:web-runtime
                 :name eikonal.harness.native.web:+web-service-name+
                 :context host
                 :configuration
                 (eikonal.harness.native.web:make-web-config config)))

(defun %web-search-deepseek-service (host config)
  (make-instance 'eikonal.harness.native.web-search-deepseek:web-search-deepseek-service
                 :dependencies
                 (list eikonal.harness.native.web:+web-service-name+
                       eikonal.harness.native.agent:+agents-service-name+)
                 :context host
                 :web
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.web:+web-service-name+)
                 :credentials
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.credentials:+credentials-service-name+)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :configuration
                 (eikonal.harness.native.web-search-deepseek:make-web-search-deepseek-config
                  config)))

(defun %web-fetch-http-service (host config)
  (make-instance 'eikonal.harness.native.web-fetch-http:web-fetch-http-service
                 :dependencies
                 (list eikonal.harness.native.web:+web-service-name+)
                 :context host
                 :web
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.web:+web-service-name+)
                 :configuration
                 (eikonal.harness.native.web-fetch-http:make-web-fetch-http-config
                  config)))

(defun %tool-runtime-service (host config)
  (make-instance 'eikonal.harness.native.tools:tool-runtime-service
                 :name eikonal.harness.native.tools:+tool-runtime-service-name+
                 :dependencies
                 (list eikonal.harness.native.system-prompt:+system-prompt-service-name+
                       eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+
                       eikonal.harness.native.user-approval:+approval-service-name+
                       eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+
                       eikonal.harness.native.working-directory:+working-directory-service-name+)
                 :context host
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :configuration
                 (eikonal.harness.native.tools:make-tool-runtime-config config)
                 :ptc-runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+)
                 :approval
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.user-approval:+approval-service-name+)
                 :sandbox-policy
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+)
                 :working-directory
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.working-directory:+working-directory-service-name+)
                 :warn
                 (let ((logger (eikonal.harness.native.host:context-logger host)))
                   (lambda (control &rest arguments)
                     (apply #'eikonal.harness.native.host:logger-warn
                            logger control arguments)))))

(defun %native-executor (host config)
  (declare (ignore config))
  (make-instance 'eikonal.harness.native.tool-executor:native-executor
                 :dependencies
                 (list eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :registry
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)))

(defun %system-prompt (host config)
  (eikonal.harness.native.system-prompt:make-system-prompt
   :name eikonal.harness.native.system-prompt:+system-prompt-service-name+
   :context host
   :configuration
   (eikonal.harness.native.system-prompt:make-system-prompt-config config)
   :emit (eikonal.harness.native.host:emitter-capability host)))

(defun %llm-deepseek-service (host config)
  (make-instance 'eikonal.harness.native.llm-deepseek:llm-deepseek-service
                 :dependencies
                 (list 'eikonal.harness.native.llm:llm)
                 :context host
                 :configuration
                 (eikonal.harness.native.llm-deepseek:make-llm-deepseek-config config)
                 :fetch (getf config :fetch)
                 :settings
                 (eikonal.harness.native.host:host-service
                  host 'eikonal.harness.native.settings:settings)
                 :credentials
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.credentials:+credentials-service-name+)
                 :extensions
                 (eikonal.harness.native.host:host-service
                  host
                  'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions)
                 :attachments
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.attachment:+attachments-service-name+)
                 :fs
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.fs:+fs-service-name+)))

(defun %agent-loop-service (host config)
  (make-instance 'eikonal.harness.native.agent-loop:agent-loop-service
                 :name eikonal.harness.native.agent-loop:+agent-loop-service-name+
                 :dependencies
                 (list eikonal.harness.native.agent:+agents-service-name+
                       eikonal.harness.native.session:+sessions-service-name+
                       eikonal.harness.native.tools:+tool-runtime-service-name+
                       eikonal.harness.native.system-prompt:+system-prompt-service-name+
                       eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :context host
                 :configuration
                 (eikonal.harness.native.agent-loop:make-agent-loop-settings config)
                 :agents
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.agent:+agents-service-name+)
                 :sessions
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.session:+sessions-service-name+)
                 :tool-runtime
                 (eikonal.harness.native.host:host-service
                  host eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :system-prompt
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :settings
                 (eikonal.harness.native.host:host-service
                  host 'eikonal.harness.native.settings:settings)
                 :persistence
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-persistence:+session-persistence-service-name+)))

(defun %agent-presets-service (host config)
  (make-instance 'eikonal.harness.native.agent-preset-registry:agent-presets-service
                 :dependencies
                 (list eikonal.harness.native.session-projection:+session-projections-service-name+)
                 :name
                 eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+
                 :context host
                 :configuration
                 (eikonal.harness.native.agent-preset-registry:make-agent-preset-registry-config
                  config)
                 :projections
                 (eikonal.harness.native.host:host-service
                  host
                  eikonal.harness.native.session-projection:+session-projections-service-name+)))

(defun %mcp-resource-runtime-service (host config)
  (make-instance 'eikonal.harness.native.mcp-resources:mcp-resource-runtime-service
                 :dependencies
                 (list eikonal.harness.native.tools:+tool-runtime-service-name+)
                 :context host
                 :services
                 (list :tools
                       (eikonal.harness.native.host:host-service
                        host eikonal.harness.native.tools:+tool-runtime-service-name+)
                       :prompts
                       (eikonal.harness.native.host:host-service
                        host
                        eikonal.harness.native.system-prompt:+system-prompt-service-name+))
                 :configuration config))

(defun %permission-preset-service (host config)
  (make-instance
   'eikonal.harness.native.permission-presets:permission-preset-service
   :dependencies
   (list eikonal.harness.native.shell:+shell-service-name+
         eikonal.harness.native.user-approval:+approval-service-name+
         eikonal.harness.native.session:+sessions-service-name+
         eikonal.harness.native.session-projection:+session-projections-service-name+)
   :name eikonal.harness.native.permission-presets:+permission-presets-service-name+
   :context host
   :shell
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.shell:+shell-service-name+)
   :approval
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.user-approval:+approval-service-name+)
   :sessions
   (eikonal.harness.native.host:host-service
    host eikonal.harness.native.session:+sessions-service-name+)
   :projections
   (eikonal.harness.native.host:host-service
    host
    eikonal.harness.native.session-projection:+session-projections-service-name+)
   :settings
   (eikonal.harness.native.host:host-service
    host 'eikonal.harness.native.settings:settings)
   :commands
   (eikonal.harness.native.host:host-service
    host 'eikonal.harness.native.commands:+commands-service-name+)
   :configuration
   (eikonal.harness.native.permission-presets:make-permission-presets-config
    config)))

(defun host-rows (config)
  "The host face's rows for CONFIG.

CONFIG is a resolved driver configuration; see RESOLVE-CONFIG.  Every path, mode,
and route the upstream bundle computes with an expression is read from it here."
  (let* ((view (ensure-driver-config config))
         (home (driver-config-home view))
         (workspace (driver-config-workspace view))
         (mode (driver-config-permission-mode view))
         (approval (if (eq mode :danger-full-access) :never :ask))
         (provider (driver-config-provider view))
         (model (driver-config-model view))
         (api-key-env (driver-config-api-key-env view))
         (base-url (driver-config-base-url view)))
    (list
     (row "timer" "native-context-plugin"
          (list :services (vector '%timer-service)))
     (row "llm" "native-context-plugin"
          (list :services (vector '%llm-runtime)))
     (row "deepseek-llm-api-extensions" "native-context-plugin"
          (list :services (vector '%deepseek-llm-api-extensions)))
     (row "agent" "native-context-plugin"
          (list :services (vector '%agent-registry)))
     ;; The native session store through the service-bundle row.  The row states
     ;; the native keyword the hosted rule below constructs and maps it to the
     ;; key consumers resolve, +SESSIONS-SERVICE-NAME+.
     (row "session" "native-context-plugin"
          (list :services (vector '%session-store)))
     (row "session-projection" "native-context-plugin"
          (list :services (vector '%session-projections)))
     (row "storage" "native-context-plugin"
          (list :services (vector '%storage-hub)))
     (row "storage-json" "native-context-plugin"
          (list :services (vector '%storage-json-service)
                :provide nil
                :config (list :root (join-path home "storages"))))
     (row "storage-domain" "native-context-plugin"
          (list :services (vector '%storage-domain-service)
                :provide nil
                :config (list :backend "json")))
     (row "subprocess" "native-context-plugin"
          (list :services (vector '%local-subprocess-runtime)))
     ;; Upstream's `@deepseek-ai/dsh-sandbox-local' row.  The Linux/bwrap rung is
     ;; ported (EIKONAL.HARNESS.SANDBOX.SANDBOX-LOCAL); the row used to name the abstract
     ;; `sandbox-provider', which has no SANDBOX-CONFINE method at all, so every
     ;; `workspace-write' command died instead of being wrapped; a host that
     ;; cannot run bwrap still fails closed rather than running unconfined.  See
     ;; log.md §4.8.
     (row "sandbox" "native-context-plugin"
          (list :services (vector '%local-sandbox-provider)))
     ;; EXTRA-ROOTS 是这一行在原始版本之外的成员：`workspace-write' 时除工作区
     ;; root 之外还允许写的绝对目录（eikonal 把 local-projects 放进来）。没有就
     ;; 整格不写 —— 成员缺失与空数组是两件事，和 :WORKSPACE-ROOT 的理由一样。
     (row "sandbox-policy" "native-context-plugin"
          (list :services (vector '%sandbox-policy)
                :config (append (list :mode mode :workspace-root workspace)
                                (when (driver-config-extra-roots view)
                                  (list :extra-roots (driver-config-extra-roots view))))))
     ;; Upstream carries `timeoutMs: 60000' here (bundle/base/cordis.patch.yml);
     ;; without it the executor's own 120000 default applied, which is twice the
     ;; command budget the standard profile states.  log.md §4.7 lists this row
     ;; among those that must spell their value out.
     (row "bash-sandbox" "native-context-plugin"
          (list :services (vector '%sandbox-bash-executor)
                :config (list :timeout-ms 60000)))
     (row "approval" "native-context-plugin"
          (list :services (vector '%approval-service)
                :config (list :policy approval)))
     ;; log.md §4.7 lists this row's `presets' among the values the upstream bundle
     ;; states concretely.  Without them the plugin's own two-entry default applies,
     ;; and a `read-only' deployment -- which the sandbox-policy default already
     ;; selects, so `DSH_PERMISSION_MODE=read-only' is a supported mode -- matches
     ;; neither entry: the constructor refuses the row, and because the projection,
     ;; the session seed, and `/permission' are all registered after it, the whole
     ;; permission surface went missing instead of the row merely staying inactive.
     ;; The labels are the plugin's own, which are upstream's defaults; upstream's
     ;; bundle table states neither labels nor a read-only label.
     (row "permission" "native-context-plugin"
          (list :services (vector '%permission-preset-service)
                :config (list :presets
                (list "read-only"
                      (list :sandbox :read-only :approval :ask)
                      "workspace-write"
                      (list :sandbox :workspace-write :approval :ask
                            :name "workspace-write"
                            :description "Write inside the workspace and permitted temporary directories; wider retries require approval.")
                      "danger-full-access"
                      (list :sandbox :danger-full-access :approval :never
                            :name "danger-full-access"
                            :description "Full file access without approval prompts.")))))
     (row "shell-env" "native-context-plugin"
          (list :services (vector '%shell-env-service)))
     ;; The file-backed provider is the native SETTINGS-FILE-SERVICE, provided under the
     ;; seam's one key (+SETTINGS-SERVICE-NAME+, this package's own SETTINGS symbol).
     (row "settings" "native-context-plugin"
          (list :services (vector '%settings-service)))
     (row "credentials" "native-context-plugin"
          (list :services (vector '%credentials-local-service)))
     (row "session-persistence-jsonl" "native-context-plugin"
          (list :services (vector '%jsonl-session-persistence)
                :config (list :root (join-path home "sessions"))))
     (row "attachment-local" "native-context-plugin"
          (list :services (vector '%local-attachment-store)))
     (row "session-log-deepseek" "native-context-plugin"
          (list :services (vector '%session-log-deepseek-service) :provide nil))
     (row "session-title" "native-context-plugin"
          (list :services (vector '%session-title-service)
                :config (list :fallback-max-words 5 :fallback-max-bytes 40 :max-title-bytes 80)))
     (row "session-title-llm" "native-context-plugin"
          (list :services (vector '%first-prompt-service) :provide nil
                :config (list :target-words 5 :target-cjk-characters 10
                              :max-input-bytes 4096 :max-output-tokens 64
                              :timeout-ms 60000)))
     (row "user-questions" "native-context-plugin"
          (list :services (vector '%user-question-service)))
     (row "agent-default-model" "native-context-plugin"
          (list :services (vector '%agent-default-model-service)
                :config (list :provider provider :model model)))
     (row "jobs" "native-context-plugin"
          (list :services (vector '%local-job-registry)))
     ;; Upstream's base tree places this row after `jobs' and before `settings';
     ;; the driver's dependency order puts `settings' earlier, so the row keeps the
     ;; one neighbour it can.  The service instance names the agent registry and
     ;; the projection registry as its dependencies, so the row states no inject.
     (row "llm-retry" "native-context-plugin"
          (list :services (vector '%llm-retry-service) :provide nil))
     (row "session-projection-cache" "native-context-plugin"
          (list :services (vector '%session-projection-cache-service)
                :config (list :write-every-events 200 :write-interval-ms 5000)))
     (row "fs-observation-policy" "native-context-plugin"
          (list :services (vector '%fs-observation)
                :provide nil))
     (row "fs-sandbox" "native-context-plugin"
          (list :services (vector '%sandboxed-file-system)))
     ;; Upstream 0.2.x mounts the session working directory and its tool in the
     ;; shared base tree, ahead of the projections that fold it and the tools that
     ;; read it; both services state those dependencies themselves, so the row
     ;; order is presentation rather than a requirement.
     (row "working-directory" "native-context-plugin"
          (list :services (vector '%working-directory-service)))
     (row "tool-working-directory" "native-context-plugin"
          (list :services (vector '%working-directory-tool) :provide nil))
     (row "skill" "native-context-plugin"
          (list :services (vector '%skill-registry)))
     (row "commands" "native-context-plugin"
          (list :services (vector '%command-runtime-service)))
     (row "command-feedback" "native-context-plugin"
          (list :services (vector '%session-feedback-service
                                  '%command-feedback-service)
                :provide (list (cons :session-feedback-service
                                     eikonal.harness.native.command-feedback:+session-feedback-service-name+))))
     (row "goal" "native-context-plugin"
          (list :services (vector '%goal-service)))
     (row "goal-round-driver" "native-context-plugin"
        (list :services (vector '%goal-round-driver-service) :provide nil))
     (row "token-meter" "native-context-plugin"
          (list :services (vector '%token-meter-service)))
     (row "image-offload" "native-context-plugin"
          (list :services (vector '%compaction-image-offload-service)
                :provide nil))
     (row "session-checkpoint-policy" "native-context-plugin"
          (list :services (vector '%checkpoint-policy) :provide nil))
     ;; Upstream's `spill-local' row carries no config: the store then takes its
     ;; process-private temporary root, which that package's own comment gives as
     ;; the security default (a spilled tool result must not be readable by other
     ;; local users).  Pinning it under the home directory kept possibly-content
     ;; bearing spills there for the whole retention window instead.
     (row "spill-local" "native-context-plugin"
          (list :services (vector '%local-spill-store)))
     (row "spill-policy" "native-context-plugin"
          (list :services (vector '%spill-policy-service)
                :provide nil
                :config (list :max-inline-tokens 200)))
     (row "timeout-policy" "native-context-plugin"
          (list :services (vector '%timeout-policy) :provide nil))
     (row "repeat-tool-reminder" "native-context-plugin"
          (list :services (vector '%repeat-tool-reminder)
                :provide nil))
     (row "ptc-runtime" "native-context-plugin"
          (list :services (vector '%ptc-runtime)))
     (row "web" "native-context-plugin"
          (list :services (vector '%web-runtime)
                :config (list :search-provider "deepseek-official"
                              :fetch-provider "http")))
     (row "web-search-deepseek" "native-context-plugin"
          (list :services (vector '%web-search-deepseek-service)
                :provide nil
                :config (list :api-key-env api-key-env)))
     (row "web-fetch-http" "native-context-plugin"
          (list :services (vector '%web-fetch-http-service) :provide nil))
     (row "mcp-resources" "native-context-plugin"
          (list :services (vector '%mcp-resource-runtime-service) :provide nil))
     ;; The declarative preset registry.  Its default names the composition the
     ;; deployment ships; the preset rows themselves arrive with the split of the
     ;; agent face, which is still mounted at the root here (log §7.36).
     (row "agent-presets" "native-context-plugin"
          (list :services (vector '%agent-presets-service)
                :config (list :default "standard")))
     ;; The tool registry is the native service now.  Its prompt registry and its
     ;; four capability seams are constructor arguments the hosted rule resolves;
     ;; the service instance states them as dependencies, so the row states no
     ;; inject list.  The row's `:provide' entry maps the service's own name
     ;; (`:TOOL-RUNTIME-SERVICE') onto +TOOL-RUNTIME-SERVICE-NAME+, the key every
     ;; consumer resolves.
     (row "tools" "native-context-plugin"
          (list :services (vector '%tool-runtime-service)))
     ;; Execution form as a composition decision, as upstream's bundle states it.
     (row "tool-executor-native" "native-context-plugin"
          (list :services (vector '%native-executor) :provide nil))
     ;; The persona text travels here rather than on the agent face's `persona'
     ;; row: `persona' registers the `deployment:persona-prefix' prompt section,
     ;; which this row owns, and the preset comment says the row exists to
     ;; *shadow* the deployment default inside the preset's own scope.  A driver
     ;; that mounts one preset at the root has no such scope, so the deployment
     ;; row carries the text — which is exactly what the mode bundle does.
     (row "system-prompt" "native-context-plugin"
          (list :services (vector '%system-prompt)
                ;; 0.2.x keeps the persona prefix only: the working directory
                ;; reaches the model as required runtime context from the service
                ;; above, and the `cwd' prompt variable no longer exists.
                :config (list :persona-prefix (persona-prefix config))))
     (row "llm-deepseek" "native-context-plugin"
          (list :services (vector '%llm-deepseek-service)
                :provide nil
                :config
                (append (list :api-key-env api-key-env
                              ;; The transport seam.  A package-qualified symbol,
                              ;; not a function: the tree is read back from a data
                              ;; file.
                              :fetch 'eikonal.harness.util.http:http-request)
                        (when base-url (list :base-url base-url)))))
     (row "agent-loop" "native-context-plugin"
          (list :services (vector '%agent-loop-service)
                :config (list :agents #()))))))

(defun flatten-rows (rows)
  "ROWS with every container kept beside the rows it holds, in mount order.

A group is an entry in the loader's tree, and so is the `agent-preset' row whose
`:plugins' config holds the agent face: both are part of what the driver declares,
so flattening counts the container and its children alike."
  (loop for entry in rows
        append (let ((children
                       (cond ((getf entry :group) (getf entry :config))
                             ((getf (getf entry :config) :plugins)
                              (coerce (getf (getf entry :config) :plugins) 'list))
                             ;; A service-bundle row keeps the declared payload
                             ;; one level deeper; the preset's child rows live at
                             ;; `:config :config :plugins'.
                             ((getf (getf (getf entry :config) :config) :plugins)
                              (coerce (getf (getf (getf entry :config) :config) :plugins)
                                      'list)))))
                 (if children
                     (cons entry (flatten-rows children))
                     (list entry)))))
