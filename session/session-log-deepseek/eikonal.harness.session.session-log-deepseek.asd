(defsystem "eikonal.harness.session.session-log-deepseek"
  :description "Common Lisp port of the harness incremental DeepSeek session-log contribution"
  :long-description
  "Port of @deepseek-ai/dsh-session-log-deepseek from TypeScript to Common Lisp.

Registers one top-level request field for official DeepSeek requests: the
incremental session log, which carries the canonical events appended since the
last acceptance watermark.  Accepted sequence watermarks live in the canonical
log itself, so restart recovery conservatively resends an uncertain tail without
maintaining a second store.

See src/index.lisp for the deviations, chief among them the acceptance fold
cache being an EQ weak table rather than a JavaScript WeakMap, the acceptance
event's payload being read with keyword keys, and the companion invariant plugin
having no counterpart because it needs DSH-INVARIANTS.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.util.json"
               "eikonal.harness.llm.deepseek-llm-api-extensions")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-log-deepseek/tests"))))

(defsystem "eikonal.harness.session.session-log-deepseek/tests"
  :description "FiveAM test suite for the incremental session-log contribution port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-log-deepseek"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.llm.llm"
               "eikonal.harness.llm.deepseek-llm-api-extensions"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-log-deepseek/tests '#:run-tests)))
