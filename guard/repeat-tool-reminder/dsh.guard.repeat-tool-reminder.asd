(defsystem "dsh.guard.repeat-tool-reminder"
  :description "Common Lisp port of the harness advisory repeat-tool-call detector"
  :long-description
  "Port of @deepseek-ai/dsh-repeat-tool-reminder from TypeScript to Common Lisp.

An advisory per-agent repeat-call detector.  It counts consecutive identical
tool calls — per agent, over the full canonical argument string — and enriches
the post-execute decision with a model-facing reminder when the run length hits
a configured threshold.  It never vetoes or rewrites a call: it counts first,
delegates to the rest of the post-execute chain, then folds its reminder onto
whatever came back.  A user interjection resets the calling agent's chain.

See src/index.lisp for the deviations, chief among them the wildcard matcher
replacing the original's compiled regular expressions and the per-agent chain
table being an EQ weak table rather than a JavaScript WeakMap.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.util.json"
               "dsh.llm.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.guard.repeat-tool-reminder/tests"))))

(defsystem "dsh.guard.repeat-tool-reminder/tests"
  :description "FiveAM test suite for the repeat-tool-call detector port"
  :depends-on ("dsh.guard.repeat-tool-reminder"
               "cordis"
               "dsh.util.json"
               "dsh.llm.llm"
               "dsh.core.session"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.core.tools"
               "dsh.test-support.agent-loop-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.guard.repeat-tool-reminder/tests '#:run-tests)))
