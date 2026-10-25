(defsystem "eikonal.harness.experimental.agent-team"
  :description "Common Lisp port of the agent team's task view"
  :long-description
  "Port of @deepseek-ai/dsh-agent-team's task-view derivation: readiness against the
blocker graph, the owner's display name, and the advisory write-scope overlaps.

ROSTER.LISP is member resolution and the durable message-acceptance rule.
Not ported: the TeamRoster lifecycle, the session-event projection, and the Remote surface.

Components load in the order PACKAGE, TASK-VIEW, ROSTER, TASK-GRAPH, PROJECTION,
VALIDATION, SPAWN."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cl-ppcre" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "task-view")
                             (:file "roster")
                             (:file "task-graph")
                             (:file "projection")
                             (:file "validation")
                             (:file "spawn"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.agent-team/tests"))))

(defsystem "eikonal.harness.experimental.agent-team/tests"
  :description "FiveAM test suite for the agent team task view"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.agent-team" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.agent-team/tests '#:run-tests)))
