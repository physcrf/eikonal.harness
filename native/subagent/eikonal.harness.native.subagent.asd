(defsystem "eikonal.harness.native.subagent"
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
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "alexandria"
               "eikonal.harness.native.service"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.attachment"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.jobs"
               "eikonal.harness.native.session-projection"
               ;; The durable projection cache is ported too: its name and class
               ;; come from that package (a context resolves a service name by
               ;; identity), and this port adapts it onto its cache seam.
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.config"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.user-approval"
               ;; The permission roster is ported, and a context resolves a
               ;; service name by identity: the name and the class this port
               ;; adapts onto its roster seam have to come from that package.
               "eikonal.harness.native.user-approval"
               ;; permission-presets / sandbox-policy / projection-cache packages
               ;; moved with their owners (RH3.4).
               "eikonal.harness.native.commands"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.native.workspace"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "services")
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
                             (:file "activation")
                             (:file "subagent-spawn-in-process-package")
                             (:file "subagent-spawn-in-process-index")
                             (:file "subagent-fork-in-process-package")
                             (:file "subagent-fork-in-process-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.subagent/tests"))))

(defsystem "eikonal.harness.native.subagent/tests"
  :description "FiveAM test suite for the subagent delegation seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session-persistence"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.jobs"
               "eikonal.harness.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "subagent-spawn-in-process-test-package")
                             (:file "subagent-spawn-in-process-test-suite")
                             (:file "subagent-spawn-in-process-test-provider")
                             (:file "subagent-fork-in-process-test-package")
                             (:file "subagent-fork-in-process-test-suite")
                             (:file "subagent-fork-in-process-test-provider")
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
             (symbol-call '#:eikonal.harness.native.subagent/tests '#:run-tests)))
