(defsystem "eikonal.harness.hooks.codex"
  :description "Common Lisp port of the Codex hook bridge"
  :long-description
  "Port of @deepseek-ai/dsh-hooks-codex from TypeScript to Common Lisp.

CONFIG.LISP is ported: Codex's five-event hook subset, with synchronous
command-only hooks, `async: true' and unsupported types recorded as skipped with
their reasons, the `timeout' / `timeoutSec' alias, matcherless events, and no
command substitution.  The bridge itself still waits on the extension points this
port has not wired for hooks; see log.md.

PAYLOADS.LISP ports the per-event stdin shapes (Codex's hook input schema: the
routed model, a null transcript path, turn ids, and the `{ command }' tool input).

BRIDGE.LISP is the plugin: it loads one hooks.json and registers SessionStart,
UserPromptSubmit, PreToolUse, PostToolUse, and Stop, honoring only blocking
decisions.  Components load in the order PACKAGE, CONFIG, PAYLOADS, BRIDGE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json"
               "eikonal.harness.hook.hook-protocol"
               "eikonal.harness.shell.shell"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.llm.llm"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.session.working-directory"
               "schemastery")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config")
                             (:file "payloads")
                             (:file "bridge"))))
  :in-order-to ((test-op (test-op "eikonal.harness.hooks.codex/tests"))))

(defsystem "eikonal.harness.hooks.codex/tests"
  :description "FiveAM test suite for the Codex hook config port"
  :depends-on ("eikonal.harness.hooks.codex" "eikonal.harness.util.json" "cordis"
               "eikonal.harness.shell.shell" "eikonal.harness.core.session" "eikonal.harness.core.agent" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.hooks.codex/tests '#:run-tests)))
