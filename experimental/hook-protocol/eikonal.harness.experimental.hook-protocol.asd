(defsystem "eikonal.harness.experimental.hook-protocol"
  :description "Common Lisp port of the shared hook protocol"
  :long-description
  "Port of @deepseek-ai/dsh-hook-protocol from TypeScript to Common Lisp.

MATCHER.LISP interprets a dialect's matcher patterns, CODEC.LISP decodes a hook
process outcome, MERGE.LISP folds every matched hook into one most-restrictive
outcome, and EVENTS.LISP writes the durable invocation/result records.

RUNNER.LISP executes a configured command through the shell executor and decodes
its outcome; POINT.LISP selects the groups for one point, runs every hook, and
folds the results.  Detached-run quiescence is not ported: it needs the port's
fiber layer, and the stale `run-point`/`detached` generation that sketched it
never compiled and was removed on 2026-10-20 (see log.md §零).

Components load in the order PACKAGE, TYPES, MATCHER, CODEC, MERGE, EVENTS,
RUNNER, POINT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.shell.shell" "cl-ppcre" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "types")
                             (:file "matcher")
                             (:file "codec")
                             (:file "merge")
                             (:file "runner")
                             (:file "events")
                             (:file "point"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.hook-protocol/tests"))))

(defsystem "eikonal.harness.experimental.hook-protocol/tests"
  :description "FiveAM test suite for the hook protocol port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.hook-protocol" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.hook-protocol/tests '#:run-tests)))
