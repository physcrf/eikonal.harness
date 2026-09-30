(defsystem "dsh.context.agent-instructions"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.util.json"
               "dsh.util.values"
               "dsh.util.home-paths"
               "dsh.util.timeout"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.tools"
               "dsh.session.session-projection"
               "dsh.fs.fs")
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
  :in-order-to ((test-op (test-op "dsh.context.agent-instructions/tests"))))

(defsystem "dsh.context.agent-instructions/tests"
  :description "FiveAM test suite for the workspace instruction loader port"
  :depends-on ("dsh.context.agent-instructions"
               "dsh.core.agent-loop"
               "dsh.test-support.agent-loop-testkit"
               "dsh.core.scope"
               "dsh.core.tools"
               "dsh.session.session-projection"
               "dsh.fs.fs"
               "dsh.fs.fs-local"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.util.timeout"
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
             (symbol-call '#:dsh.context.agent-instructions/tests '#:run-tests)))