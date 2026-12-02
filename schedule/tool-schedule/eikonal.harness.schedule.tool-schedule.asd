(defsystem "eikonal.harness.schedule.tool-schedule"
  :description "Common Lisp port of the host-task Schedule tools"
  :long-description
  "Port of @deepseek-ai/dsh-tool-schedule after the host-task upgrade: the four
tools `schedule_create', `schedule_list', `schedule_view', and `schedule_edit' over
the host store, plus the shared `tool:schedule' authorization section.

WIRE.LISP translates the parameter maps into the wire schema DEFINE-TOOL compiles;
RUNTIME.LISP owns the refusal shape, the delegated-caller refusal, and the section;
HOST-TOOLS.LISP defines the four tools and their registration."
  :version "0.2.0"
  :license "MIT"
  :depends-on ("uiop" "cordis" "eikonal.harness.util.json" "eikonal.harness.native.session" "eikonal.harness.native.agent" "eikonal.harness.native.tools" "eikonal.harness.schedule.schedule" "eikonal.harness.schedule.schedule-runtime" "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "wire")
                             (:file "runtime")
                             (:file "host-tools")
                             (:file "composition"))))
  :in-order-to ((test-op (test-op "eikonal.harness.schedule.tool-schedule/tests"))))
(defsystem "eikonal.harness.schedule.tool-schedule/tests"
  :description "FiveAM test suite for the Schedule tools' decision layer"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.agent-loop-testkit"
               "alexandria"
               "eikonal.harness.util.test-support"
               "eikonal.harness.schedule.tool-schedule" "fiveam" "eikonal.harness.util.json"
               "eikonal.harness.native.tool-executor")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "host-tools")
                             (:file "composition"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.schedule.tool-schedule/tests '#:run-tests)))
