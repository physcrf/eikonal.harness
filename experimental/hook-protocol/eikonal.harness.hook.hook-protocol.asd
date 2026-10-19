(defsystem "eikonal.harness.hook.hook-protocol"
  :description "Common Lisp port of the shared hook protocol library"
  :long-description
  "Port of @deepseek-ai/dsh-hook-protocol from TypeScript to Common Lisp.

The dialect-neutral parts of the Claude Code and Codex hook bridges: matcher
selection, decoded-outcome merging, and output decoding.  The bridges own their
distinct payloads, environment rules, and typed extension-point mappings.

The command runner executes through this port's shell executor; the durable
`hook/invoked`/`hook/result` helpers append to a session; and detached run
quiescence is a thunk registry drained on disposal (see detached.lisp for the
synchronous reading).

RUN-POINT.LISP is the shared body of both bridges' `runPoint': it runs every
matched command hook, writes the durable invoked/result pair, and folds the
outcomes.  Components load in the order PACKAGE, TYPES, MATCHER, MERGE, CODEC,
RUNNER, EVENTS, DETACHED, RUN-POINT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.shell.shell"
               "eikonal.harness.core.session"
               "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "matcher")
                             (:file "merge")
                             (:file "codec")
                             (:file "runner")
                             (:file "events")
                             (:file "detached")
                             (:file "run-point"))))
  :in-order-to ((test-op (test-op "eikonal.harness.hook.hook-protocol/tests"))))

(defsystem "eikonal.harness.hook.hook-protocol/tests"
  :description "FiveAM test suite for the hook protocol port"
  :depends-on ("eikonal.harness.hook.hook-protocol"
               "eikonal.harness.shell.shell"
               "eikonal.harness.core.session"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "runner"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.hook.hook-protocol/tests '#:run-tests)))
