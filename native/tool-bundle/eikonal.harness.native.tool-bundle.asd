(defsystem "eikonal.harness.native.tool-bundle"
  :description "The native tool providers, folded into one bundle"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.closed-set" "eikonal.harness.native.service" "eikonal.harness.native.tools" "eikonal.harness.native.tools" "eikonal.harness.util.json" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.native.agent" "eikonal.harness.native.session" "eikonal.harness.native.system-prompt" "eikonal.harness.native.shell" "eikonal.harness.native.shell" "eikonal.harness.native.sandbox" "eikonal.harness.native.sandbox" "eikonal.harness.native.user-approval" "eikonal.harness.native.jobs" "eikonal.harness.util.timeout" "eikonal.harness.util.workspace-path" "eikonal.harness.util.threads" "eikonal.harness.native.shell" "eikonal.harness.util.crypto" "eikonal.harness.native.llm" "eikonal.harness.native.workspace" "eikonal.harness.native.fs" "eikonal.harness.native.fs" "eikonal.harness.native.attachment" "eikonal.harness.util.output-retention" "eikonal.harness.native.subprocess" "eikonal.harness.native.spill" "eikonal.harness.native.goal" "eikonal.harness.native.session-projection" "cl-ppcre" "sb-md5" "eikonal.harness.native.skill" "eikonal.harness.native.settings" "eikonal.harness.native.subagent" "eikonal.harness.native.agent-preset-registry" "plump" "eikonal.harness.native.web" "eikonal.harness.native.workflow")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "tool-ask-user-package")
                             (:file "tool-ask-user-timed")
                             (:file "tool-ask-user-index")
                             (:file "tool-bash-package")
                             (:file "tool-bash-errors")
                             (:file "tool-bash-render")
                             (:file "tool-bash-background")
                             (:file "tool-bash-index")
                             (:file "tool-bash-persistent-package")
                             (:file "tool-bash-persistent-errors")
                             (:file "tool-bash-persistent-config")
                             (:file "tool-bash-persistent-index")
                             (:file "tool-executor-package")
                             (:file "tool-executor-index")
                             (:file "tool-fs-package")
                             (:file "tool-fs-errors")
                             (:file "tool-fs-read-render")
                             (:file "tool-fs-diff")
                             (:file "tool-fs-read-target")
                             (:file "tool-fs-sandbox")
                             (:file "tool-fs-read-image")
                             (:file "tool-fs-read")
                             (:file "tool-fs-write")
                             (:file "tool-fs-edit")
                             (:file "tool-fs-error")
                             (:file "tool-fs-patch-plan")
                             (:file "tool-fs-patch-commit")
                             (:file "tool-fs-apply-patch-tool")
                             (:file "tool-fs-index")
                             (:file "tool-fs-search-package")
                             (:file "tool-fs-search-errors")
                             (:file "tool-fs-search-direct-call")
                             (:file "tool-fs-search-search-core")
                             (:file "tool-fs-search-presentation")
                             (:file "tool-fs-search-glob")
                             (:file "tool-fs-search-grep")
                             (:file "tool-fs-search-index")
                             (:file "tool-goal-package")
                             (:file "tool-goal-errors")
                             (:file "tool-goal-authority")
                             (:file "tool-goal-wrapup")
                             (:file "tool-goal-index")
                             (:file "tool-jobs-package")
                             (:file "tool-jobs-errors")
                             (:file "tool-jobs-index")
                             (:file "tool-present-package")
                             (:file "tool-present-errors")
                             (:file "tool-present-index")
                             (:file "tool-skill-package")
                             (:file "tool-skill-errors")
                             (:file "tool-skill-catalog")
                             (:file "tool-skill-index")
                             (:file "tool-subagent-package")
                             (:file "tool-subagent-model-selection")
                             (:file "tool-subagent-model-selection-state")
                             (:file "tool-subagent-list-models")
                             (:file "tool-subagent-model-selection-settings")
                             (:file "tool-subagent-preset-selection")
                             (:file "tool-subagent-index")
                             (:file "tool-subagent-control-package")
                             (:file "tool-subagent-control-index")
                             (:file "tool-subagent-control-list-agents")
                             (:file "tool-todo-package")
                             (:file "tool-todo-index")
                             (:file "tool-web-package")
                             (:file "tool-web-errors")
                             (:file "tool-web-trust")
                             (:file "tool-web-html-to-markdown")
                             (:file "tool-web-search")
                             (:file "tool-web-fetch")
                             (:file "tool-web-index")
                             (:file "tool-workflow-package")
                             (:file "tool-workflow-result")
                             (:file "tool-workflow-index")
                             (:file "tool-workflow-sequential-package")
                             (:file "tool-workflow-sequential-index")
                             (:file "tool-working-directory-package")
                             (:file "tool-working-directory-index")))))

;;;; RH2.6: the tool-todo tests lived in a test-only directory
;;;; (native/tool-todo/{asd,tests}); they belong to the bundle that provides the
;;;; package, so the test system is a secondary system here and the directory is
;;;; gone.  A secondary system named <bundle>/tool-todo/tests: ASDF finds it
;;;; through eikonal.harness.native.tool-bundle.asd, and the /tests suffix keeps
;;;; the isolated-suite discovery unchanged.
(defsystem "eikonal.harness.native.tool-bundle/tool-todo/tests"
  :description "FiveAM suite for the native todo_write tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-todo"
                              :serial t
                              :components ((:file "package")
                                           (:file "suite"))))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-todo/tests '#:run-tests)))

;;;; RH2.6: second test-only directory same shape (working-directory tool); its
;;;; tests move beside the tool-todo ones under the bundle that provides it.
(defsystem "eikonal.harness.native.tool-bundle/tool-working-directory/tests"
  :description "FiveAM suite for the native working-directory tool"
  :depends-on ("eikonal.harness.native.fs"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-working-directory"
                              :serial t
                              :components ((:file "package")
                                           (:file "suite")
                                           (:file "tool-working-directory"))))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-working-directory/tests '#:run-tests)))

;;;; RH2.6: third test-only directory same shape (filesystem search tools).
(defsystem "eikonal.harness.native.tool-bundle/tool-fs-search/tests"
  :description "FiveAM test suite for the native filesystem discovery tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.spill"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-fs-search"
                              :serial t
                              :components ((:file "package")
                                           (:file "suite")
                                           (:file "presentation")
                                           (:file "tools")
                                           (:file "load-path")
                                           (:file "integration"))))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-fs-search/tests '#:run-tests)))

;;;; RH2.6: tool-subagent, tool-web and tool-workflow tests, same shape: their
;;;; packages are provided by this bundle, so the suites are secondary systems
;;;; here and their test-only directories are gone.
(defsystem "eikonal.harness.native.tool-bundle/tool-subagent/tests"
  :description "FiveAM test suite for the subagent delegation tool port"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.subagent"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.agent-preset-registry"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-subagent"
                              :serial t
                              :components ((:file "package")
                                           (:file "suite")
                                           (:file "model-selection")
                                           (:file "list-models")
                                           (:file "model-selection-settings")
                                           (:file "preset-selection")
                                           (:file "tool"))))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-subagent/tests '#:run-tests)))

(defsystem "eikonal.harness.native.tool-bundle/tool-web/tests"
  :description "FiveAM test suite for the native model-facing web tools"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-web"
                              :serial t
                              :components ((:file "package")
                                           (:file "suite"))))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-web/tests '#:run-tests)))

(defsystem "eikonal.harness.native.tool-bundle/tool-workflow/tests"
  :description "FiveAM suite for the native workflow tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.workflow"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-workflow"
                              :serial t
                              :components ((:file "package")
                                           (:file "suite")
                                           (:file "main"))))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-workflow/tests '#:run-tests)))

;;;; RH2.6: tool-ask-user tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-ask-user/tests"
  :description "FiveAM suite for the native ask_user_question tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-ask-user"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "tool-ask-user")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-ask-user/tests '#:run-tests)))

;;;; RH2.6: tool-bash tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-bash/tests"
  :description "FiveAM test suite for the native model-facing bash tool"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs"
               "eikonal.harness.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-bash"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "render")
                                           (:file "background")
                                           (:file "tool")
                                           (:file "sandbox")
                                           (:file "recording")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-bash/tests '#:run-tests)))

;;;; RH2.6: tool-bash-persistent tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-bash-persistent/tests"
  :description "FiveAM test suite for the native persistent-bash tool"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.test-support"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-bash-persistent"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "format")
                                           (:file "tool")
                                           (:file "local")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-bash-persistent/tests '#:run-tests)))

;;;; RH2.6: tool-executor tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-executor/tests"
  :description "FiveAM suite for the native executor service"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.system-prompt"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-executor"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-executor/tests '#:run-tests)))

;;;; RH2.6: tool-fs tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-fs/tests"
  :description "FiveAM test suite for the native model-facing filesystem tools"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support" "eikonal.harness.native.tool-bundle"

               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs"
               "eikonal.harness.test-support"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.workspace"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-fs"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "patch-plan")
                                           (:file "render")
                                           (:file "diff")
                                           (:file "error")
                                           (:file "tools")
                                           (:file "image")
                                           (:file "integration")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-fs/tests '#:run-tests)))

;;;; RH2.6: tool-goal tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-goal/tests"
  :description "FiveAM suite for the native goal tools"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-goal"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "tool-goal")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-goal/tests '#:run-tests)))

;;;; RH2.6: tool-jobs tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-jobs/tests"
  :description "FiveAM suite for the native model-facing background-job tools"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-jobs"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "tool-jobs")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-jobs/tests '#:run-tests)))

;;;; RH2.6: tool-present tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-present/tests"
  :description "FiveAM suite for the native present tool"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-present"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-present/tests '#:run-tests)))

;;;; RH2.6: tool-skill tests folded into the bundle that provides their package.
(defsystem "eikonal.harness.native.tool-bundle/tool-skill/tests"
  :description "FiveAM suite for the native skill loader and catalog"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.tool-bundle"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.skill"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-skill"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "catalog")
                                           (:file "tool")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-skill/tests '#:run-tests)))

;;;; RH2.6: tool-subagent-control tests; the package lives in native/tool-bundle/src, so this suite is a
;;;; secondary system of eikonal.harness.native.tool-bundle.
(defsystem "eikonal.harness.native.tool-bundle/tool-subagent-control/tests"
  :description "FiveAM test suite for the subagent control tools port"
  :depends-on ("eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "tool-subagent-control"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "control")
                                           (:file "list-agents")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.tool-subagent-control/tests '#:run-tests)))
