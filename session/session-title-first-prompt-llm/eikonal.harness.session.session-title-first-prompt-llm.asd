(defsystem "eikonal.harness.session.session-title-first-prompt-llm"
  :description "Common Lisp port of the first-prompt model-backed session-title provider"
  :long-description
  "Port of @deepseek-ai/dsh-session-title-first-prompt-llm from TypeScript to
Common Lisp.

One thin plugin: it registers a model-backed title provider whose whole policy is
'propose a title from the first eligible human message', leaving route, framing,
timeout, assembly, and validation to the shared policy in
EIKONAL.HARNESS.SESSION.SESSION-TITLE-LLM.

See src/index.lisp for the deviations, the only structural one being the message
selector named and exported so its empty-request refusal is testable.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-title"
               "eikonal.harness.session.session-title-llm"
               "eikonal.harness.llm.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-title-first-prompt-llm/tests"))))

(defsystem "eikonal.harness.session.session-title-first-prompt-llm/tests"
  :description "FiveAM test suite for the first-prompt title provider port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-title-first-prompt-llm"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.session.session-title"
               "eikonal.harness.session.session-title-llm"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.agent"
               "eikonal.harness.llm.llm"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-title-first-prompt-llm/tests '#:run-tests)))
