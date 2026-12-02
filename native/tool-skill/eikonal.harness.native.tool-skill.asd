(defsystem "eikonal.harness.native.tool-skill"
  :description "The model-facing skill loader and its session catalog as a native service"
  :long-description
  "P3 migration of skill/tool-skill.  The `skill' tool definition, the durable
session catalog, and the `/name' invocation gesture are unchanged; the agent
registry, the tool registry, and the skill registry are constructor-injected
instead of resolved from the context, and the plugin tail becomes a native
service whose activate keeps every disposer and whose deactivate withdraws them
in reverse.

The components load in the order PACKAGE, ERRORS, CATALOG, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "sb-md5"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.skill"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "catalog")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-skill/tests"))))

(defsystem "eikonal.harness.native.tool-skill/tests"
  :description "FiveAM suite for the native skill loader and catalog"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.agent-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.skill-testkit"
               "eikonal.harness.native.tool-skill"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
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
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "catalog")
                             (:file "tool"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-skill/tests '#:run-tests)))
