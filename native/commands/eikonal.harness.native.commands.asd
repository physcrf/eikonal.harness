(defsystem "eikonal.harness.native.commands"
  :description "The human-command registry as a native service"
  :long-description
  "The slash-command parser, the scoped layer store, the definition and result
boundaries, the command/run + command/done lifecycle pair, and the
command-attachment admission are unchanged; the registration context, the
optional attachment store, and the host's warning sink are constructor
arguments, and the plugin tail is a native service whose activate keeps every
disposer and whose deactivate runs them in reverse.

The service-name constant, the definitions, the failure family, and the registry
state live in this system.  The `commands/change' notification still dispatches
through the host's event bus, because that is where consumers register
their observers.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "cl-ppcre"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.attachment"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.native.config"
               "eikonal.harness.native.compaction-basic"
               "eikonal.harness.native.goal"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.credentials"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               ;; merged from native/plan-mode (RH3.4): the plan controller is
               ;; a command-surface participant.
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.user-approval"
               ;; CHECKPOINT-POLICY names the session-persistence service in
               ;; its class dependency metadata.
               "eikonal.harness.native.session-persistence")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index")
                             (:file "command-compact-package")
                             (:file "command-compact-index")
                             (:file "command-goal-package")
                             (:file "command-goal-errors")
                             (:file "command-goal-index")
                             (:file "command-feedback-package")
                             (:file "command-feedback-index")
                             (:file "persona-package")
                             (:file "persona-index")
                             (:file "checkpoint-policy-package")
                             (:file "checkpoint-policy-index")
                             (:file "repeat-tool-reminder-package")
                             (:file "repeat-tool-reminder-errors")
                             (:file "repeat-tool-reminder-index")
                             ;; merged from native/plan-mode (RH3.4).
                             (:file "plan-mode-package")
                             (:file "plan-mode-errors")
                             (:file "plan-mode-index")
                             ;; merged from native/permission-presets (RH3.4).
                             (:file "permission-presets-package")
                             (:file "permission-presets-errors")
                             (:file "permission-presets-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.commands/tests"))))

(defsystem "eikonal.harness.native.commands/tests"
  :description "FiveAM suite for the native human-command registry"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.attachment"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "commands")
                             (:file "attachments"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.commands/tests '#:run-tests)))

;;;; RH2.6: checkpoint-policy tests; the package lives in native/commands/src, so this suite is a
;;;; secondary system of eikonal.harness.native.commands.
(defsystem "eikonal.harness.native.commands/checkpoint-policy/tests"
  :description "FiveAM suite for the native checkpoint policy"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support" "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "checkpoint-policy"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.checkpoint-policy/tests '#:run-tests)))

;;;; RH2.6: command-compact tests; the package lives in native/commands/src, so this suite is a
;;;; secondary system of eikonal.harness.native.commands.
(defsystem "eikonal.harness.native.commands/command-compact/tests"
  :description "FiveAM suite for the native /compact command"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "command-compact"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "command-compact")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.command-compact/tests '#:run-tests)))

;;;; RH2.6: command-goal tests; the package lives in native/commands/src, so this suite is a
;;;; secondary system of eikonal.harness.native.commands.
(defsystem "eikonal.harness.native.commands/command-goal/tests"
  :description "FiveAM suite for the native /goal command"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.attachment"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "command-goal"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "command-goal")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.command-goal/tests '#:run-tests)))

;;;; RH2.6: repeat-tool-reminder tests; the package lives in native/commands/src, so this suite is a
;;;; secondary system of eikonal.harness.native.commands.
(defsystem "eikonal.harness.native.commands/repeat-tool-reminder/tests"
  :description "FiveAM suite for the native repeat-call guard"
  :depends-on ("eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "repeat-tool-reminder"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.repeat-tool-reminder/tests '#:run-tests)))

;;;; RH2.6: command-feedback tests; the package lives in native/commands/src, so this suite is a
;;;; secondary system of eikonal.harness.native.commands.
(defsystem "eikonal.harness.native.commands/command-feedback/tests"
  :description "FiveAM test suite for the native session-feedback services"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.native.service"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.commands"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "command-feedback"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.command-feedback/tests '#:run-tests)))

;;;; RH2.6: persona tests; the package lives in native/commands/src, so this suite is a
;;;; secondary system of eikonal.harness.native.commands.
(defsystem "eikonal.harness.native.commands/persona/tests"
  :description "FiveAM suite for the native persona row"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.commands"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "persona"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "persona")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.persona/tests '#:run-tests)))

(defsystem "eikonal.harness.native.commands/plan-mode.tests"
  :description "FiveAM suite for the plan mode controller merged into commands"
  :depends-on ("eikonal.harness.native.commands"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "plan-mode-package")
                             (:file "plan-mode-suite")
                             (:file "plan-mode-projection")
                             (:file "plan-mode-controller")
                             (:file "plan-mode-tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.plan-mode/tests '#:run-tests)))

(defsystem "eikonal.harness.native.commands/permission-presets.tests"
  :description "FiveAM suite for the permission presets merged into commands"
  :depends-on ("eikonal.harness.native.commands"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "permission-presets-package")
                             (:file "permission-presets-suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.permission-presets/tests
                          '#:run-tests)))
