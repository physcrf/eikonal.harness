(defsystem "dsh.experimental.hooks-claude-code"
  :description "Common Lisp port of the Claude Code hook bridge"
  :long-description
  "Port of @deepseek-ai/dsh-hooks-claude-code from TypeScript to Common Lisp.

CONFIG.LISP parses Claude Code's event-to-matcher-group hook format into the
shared hook-protocol matcher groups, applies the two substitution tokens, and
reports the non-command hooks that were skipped.

PAYLOAD.LISP builds the JSON payload and environment a hook process receives, and
DECISION.LISP maps a merged outcome onto the decision a hook point produces.  Not
ported yet: the listeners that fire at each hook point, which need this port's
tool and agent interception surfaces.  See log.md.

Components load in the order PACKAGE, CONFIG, PAYLOAD, DECISION, BRIDGE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.util.json" "dsh.experimental.hook-protocol" "dsh.core.agent"
               "dsh.core.session" "dsh.shell.shell" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config")
                             (:file "payload")
                             (:file "decision")
                             (:file "bridge"))))
  :in-order-to ((test-op (test-op "dsh.experimental.hooks-claude-code/tests"))))

(defsystem "dsh.experimental.hooks-claude-code/tests"
  :description "FiveAM test suite for the Claude Code hook config port"
  :depends-on ("dsh.experimental.hooks-claude-code" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.experimental.hooks-claude-code/tests '#:run-tests)))
