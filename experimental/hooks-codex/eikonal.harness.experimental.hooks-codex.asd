(defsystem "eikonal.harness.experimental.hooks-codex"
  :description "Common Lisp port of the Codex hook bridge"
  :long-description
  "Port of @deepseek-ai/dsh-hooks-codex from TypeScript to Common Lisp.

CONFIG.LISP parses Codex's five-event hook subset into the shared hook-protocol
matcher groups: only synchronous command hooks run, every other hook is reported
as skipped with its reason, and no command substitution is performed.

PAYLOAD.LISP builds Codex's snake_case payloads, DECISION.LISP maps a merged
outcome onto the decision a hook point produces, and BRIDGE.LISP resolves the
configuration, loads one hook config, and runs one point.  Not ported yet: the
listeners that register at each hook point.  See log.md.

Components load in the order PACKAGE, CONFIG, PAYLOAD, DECISION, BRIDGE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "eikonal.harness.experimental.hook-protocol" "eikonal.harness.core.agent"
               "eikonal.harness.core.session" "eikonal.harness.shell.shell")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config")
                             (:file "payload")
                             (:file "decision")
                             (:file "bridge"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.hooks-codex/tests"))))

(defsystem "eikonal.harness.experimental.hooks-codex/tests"
  :description "FiveAM test suite for the Codex hook config port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.hooks-codex" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.hooks-codex/tests '#:run-tests)))
