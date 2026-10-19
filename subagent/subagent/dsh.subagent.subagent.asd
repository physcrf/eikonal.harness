(defsystem "dsh.subagent.subagent"
  :description "Common Lisp port of the harness subagent delegation seam"
  :long-description
  "Port of @deepseek-ai/dsh-subagent from TypeScript to Common Lisp.

The seam every delegation backend implements: the provider contract, the durable
child descriptor carried in the child's own log, the parent-owned discovery
catalog, the subagent identity and timing projections, the one-shot run
settlement used by the background-Task path, and the continuation manager that
owns every continuable child's lifecycle.  Backends live beside it —
the in-process driver (`ACTIVATION.LISP`) and the `fork'/'spawn' providers.

Components load in the order PACKAGE, ERRORS, TYPES, DEPTH, ASSISTANT-OUTPUT,
INBOX, INTERNAL, RUN-SETTLEMENT, DESCRIPTOR, PROJECTION-TYPES, PROJECTION,
CATALOG, CONTROL-TYPES, CONTROL, LIFECYCLE, CHILD-AGENT,
CONTINUATION-MESSAGES, OUT-OF-PROCESS, LIST-CHILDREN, CONTINUATION-ACTIVATION,
CONTINUATION, INDEX.  ERRORS precedes INDEX because every condition class must
exist before a call site names it; DESCRIPTOR precedes PROJECTION because the
identity projection folds through FOLD-SUBAGENT-DESCRIPTOR.

`client.ts' (a pure wire-type re-export) and `invariant.ts' (a companion that
belongs to `dsh-invariants') are recorded as not ported, so neither has a
counterpart.  The Typert Remote face of `index.ts' is not ported either: the
`@Remote' members become ordinary local functions and `RemoteError' becomes the
control surface's condition classes.  See src/index.lisp for the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "alexandria"
               "cl-ppcre"
               "schemastery"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.scope"
               "dsh.preset.agent-preset-registry"
               "dsh.llm.llm"
               "dsh.core.tools"
               "dsh.attachment.attachment"
               "dsh.core.system-prompt"
               "dsh.jobs.jobs"
               "dsh.session.session-projection"
               ;; The durable projection cache is ported too: its name and class
               ;; come from that package (a context resolves a service name by
               ;; identity), and this port adapts it onto its cache seam.
               "dsh.session.session-projection-cache"
               "dsh.session.session-persistence"
               "dsh.settings.settings"
               "dsh.sandbox.sandbox"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               ;; The permission roster is ported, and a context resolves a
               ;; service name by identity: the name and the class this port
               ;; adapts onto its roster seam have to come from that package.
               "dsh.interaction.permission-presets"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.util.chunked-list"
               "dsh.util.crypto"
               "dsh.util.home-paths"
               "dsh.session.working-directory"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "depth")
                             (:file "assistant-output")
                             (:file "structured")
                             (:file "inbox")
                             (:file "internal")
                             (:file "run-settlement")
                             (:file "descriptor")
                             (:file "projection-types")
                             (:file "projection")
                             (:file "catalog")
                             (:file "control-types")
                             (:file "control")
                             (:file "lifecycle")
                             (:file "archive-admission")
                             (:file "child-agent")
                             (:file "continuation-messages")
                             (:file "out-of-process")
                             (:file "list-children")
                             (:file "continuation-activation")
                             (:file "continuation")
                             (:file "index")
                             (:file "directory")
                             (:file "activation"))))
  :in-order-to ((test-op (test-op "dsh.subagent.subagent/tests"))))

(defsystem "dsh.subagent.subagent/tests"
  :description "FiveAM test suite for the subagent delegation seam port"
  :depends-on ("dsh.subagent.subagent"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.core.scope"
               "dsh.preset.agent-preset-registry"
               "dsh.core.system-prompt"
               "dsh.core.tools"
               "dsh.llm.llm"
               "dsh.session.session-persistence"
               "dsh.session.session-persistence-jsonl"
               "dsh.session.session-projection"
               "dsh.sandbox.sandbox-policy"
               "dsh.interaction.user-approval"
               "dsh.jobs.jobs"
               "dsh.test-support.agent-loop-testkit"
               "dsh.util.json"
               "dsh.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "internal")
                             (:file "harness")
                             (:file "service")
                             (:file "descriptor")
                             (:file "archive-admission")
                             (:file "assistant-output")
                             (:file "child-agent")
                             (:file "catalog")
                             (:file "continuation-messages")
                             (:file "control")
                             (:file "continuation-inheritance")
                             (:file "list-children")
                             (:file "continuation")
                             (:file "projection")
                             (:file "settlement")
                             (:file "pool")
                             (:file "directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.subagent.subagent/tests '#:run-tests)))
