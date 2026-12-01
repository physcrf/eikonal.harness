(defsystem "eikonal.harness.context.agent-instructions"
  :description "Common Lisp port of the harness workspace instruction loader"
  :long-description
  "Port of @deepseek-ai/dsh-agent-instructions from TypeScript to Common Lisp.

Workspace instruction loader for AGENTS.md-compatible files.  Baseline
instructions enter durable context before the first request; successful fs tool
touches project nested, changed, and removed instructions into the inbox.  Plugin
lifecycle reads use the optional `ctx.fs' provider, so a providerless product
mounts it as a no-op."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout"
               "eikonal.harness.llm.llm"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.fs.fs")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "digest")
                             (:file "config")
                             (:file "render")
                             (:file "files")
                             (:file "state")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.context.agent-instructions/tests"))))

(defsystem "eikonal.harness.context.agent-instructions/tests"
  :description "FiveAM test suite for the workspace instruction loader port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.context.agent-instructions"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.tools"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "config")
                             (:file "render")
                             (:file "discovery")
                             (:file "state")
                             (:file "injection")
                             (:file "nested")
                             (:file "sync"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.context.agent-instructions/tests '#:run-tests)))
