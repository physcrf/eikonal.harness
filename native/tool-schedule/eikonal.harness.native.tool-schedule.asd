(defsystem "eikonal.harness.native.tool-schedule"
  :description "The four host-task Schedule tools as a native service"
  :long-description
  "P3 migration of schedule/tool-schedule: `schedule_create', `schedule_list',
`schedule_view', and `schedule_edit' over the host task store, plus the shared
`tool:schedule' authorization section.

The plugin tail becomes two plain DEFINE-SERVICE classes.  SCHEDULE-TOOLS-SERVICE
registers the four tools and the prompt section; its registration context, the
tool registry, the prompt registry, and the task store are constructor arguments.
SCHEDULE-COMPOSITION-SERVICE couples that service with a
SCHEDULE-RUNTIME-SERVICE, so one activation installs delivery and the tools and
one deactivation stops them in reverse.

The delegated-caller refusal reads the Session header's own delegation depth
instead of probing the legacy subagent package, so this system names no package
outside the native ones.

The components load in the order PACKAGE, WIRE, RUNTIME, HOST-TOOLS, COMPOSITION."
  :version "0.2.0"
  :license "MIT"
  :depends-on ("alexandria"
               "uiop"
               "eikonal.harness.util.json"
               "eikonal.harness.native.service"
               "eikonal.harness.native.schedule"
               "eikonal.harness.native.schedule-runtime"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "wire")
                             (:file "runtime")
                             (:file "host-tools")
                             (:file "composition"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-schedule/tests"))))

(defsystem "eikonal.harness.native.tool-schedule/tests"
  :description "FiveAM suite for the Schedule tools' decision layer"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "alexandria"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.tool-schedule"
               "eikonal.harness.native.tool-executor"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.json"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "host-tools")
                             (:file "composition"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-schedule/tests '#:run-tests)))
