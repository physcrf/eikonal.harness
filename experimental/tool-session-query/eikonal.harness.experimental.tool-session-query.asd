(defsystem "eikonal.harness.experimental.tool-session-query"
  :description "Common Lisp port of the session-query tool's argument normalization"
  :long-description
  "Port of @deepseek-ai/dsh-tool-session-query's input half: the literal query normalization,
the exact ISO-8601 timestamp parser, and the sequence/time range builders.

Not ported (yet): the tool definitions, the service boundary, the workspace access checks,
and the presentation of results.

Components load in the order PACKAGE, INPUT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "input"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.tool-session-query/tests"))))

(defsystem "eikonal.harness.experimental.tool-session-query/tests"
  :description "FiveAM test suite for the session-query tool's input"
  :depends-on ("eikonal.harness.experimental.tool-session-query" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.tool-session-query/tests '#:run-tests)))
