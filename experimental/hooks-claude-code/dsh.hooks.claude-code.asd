(defsystem "dsh.hooks.claude-code"
  :description "Common Lisp port of the Claude Code hook bridge"
  :long-description
  "Port of @deepseek-ai/dsh-hooks-claude-code from TypeScript to Common Lisp.

CONFIG.LISP is ported: Claude Code's event-to-matcher-group hook format, with
command-only hooks, skipped non-command hooks, matcherless events, and
`${CLAUDE_PLUGIN_ROOT}' / `${CLAUDE_PROJECT_DIR}' substitution applied at parse
time.  The bridge itself (payload construction, dialect environment, and the
mapping onto pre-step / pre-tool / post-tool decisions) still waits on the
extension points this port has not wired for hooks; see log.md.

PAYLOADS.LISP ports the per-event stdin shapes (the Claude Code hook input
schema); the bridge's listener wiring still waits on the extension points this port
has not wired for hooks.

BRIDGE.LISP is the plugin: it loads one hooks.json and registers the
interception listeners (UserPromptSubmit, PreToolUse, PostToolUse, Stop), mapping
the merged hook outcomes onto each extension point's decision.  Components load in
the order PACKAGE, CONFIG, PAYLOADS, BRIDGE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.util.json"
               "dsh.hook.hook-protocol"
               "dsh.shell.shell"
               "dsh.core.tools"
               "dsh.subagent.subagent"
               "schemastery"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.llm.llm"
               "dsh.session.session-projection"
               "dsh.session.working-directory")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config")
                             (:file "payloads")
                             (:file "bridge"))))
  :in-order-to ((test-op (test-op "dsh.hooks.claude-code/tests"))))

(defsystem "dsh.hooks.claude-code/tests"
  :description "FiveAM test suite for the Claude Code hook config port"
  :depends-on ("dsh.hooks.claude-code" "dsh.util.json" "cordis"
               "dsh.shell.shell" "dsh.core.session" "dsh.core.agent" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.hooks.claude-code/tests '#:run-tests)))
