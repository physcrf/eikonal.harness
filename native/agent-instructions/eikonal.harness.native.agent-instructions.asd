(defsystem "eikonal.harness.native.agent-instructions"
  :description "The workspace instruction loader as a native service"
  :long-description
  "Port of context/agent-instructions.  Discovery, bounded reads,
rendering, session-visible state, reconciliation, inbox synchronization, and the
`session/event', `agent/pre-step', and `tools/result' projections are unchanged;
the agent registry, the optional filesystem, the listener capability, the warning
sink, and the row's configuration are constructor arguments instead of context
lookups, and the plugin tail becomes a native service whose activate keeps every
disposer and whose deactivate withdraws them in reverse before aborting the
projection lifecycle.  The projection registry the original injected but never
read is not carried over.

The components load in the order PACKAGE, ERRORS, DIGEST, CONFIG, RENDER, FILES,
STATE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.util.json"
               "eikonal.harness.util.values"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.fs"
               "eikonal.harness.util.workspace-path")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.agent-instructions/tests"))))

(defsystem "eikonal.harness.native.agent-instructions/tests"
  :description "FiveAM test suite for the native workspace instruction loader"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.agent-instructions"

               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "sb-posix"
               "eikonal.harness.native.host"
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
             (symbol-call '#:eikonal.harness.native.agent-instructions/tests '#:run-tests)))
