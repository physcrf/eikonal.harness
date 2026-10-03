(defsystem "dsh.session.session-title-first-prompt-llm"
  :description "Common Lisp port of the first-prompt model-backed session-title provider"
  :long-description
  "Port of @deepseek-ai/dsh-session-title-first-prompt-llm from TypeScript to
Common Lisp.

One thin plugin: it registers a model-backed title provider whose whole policy is
'propose a title from the first eligible human message', leaving route, framing,
timeout, assembly, and validation to the shared policy in
DSH.SESSION.SESSION-TITLE-LLM.

See src/index.lisp for the deviations, the only structural one being the message
selector named and exported so its empty-request refusal is testable.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.session"
               "dsh.session.session-title"
               "dsh.session.session-title-llm"
               "dsh.llm.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.session.session-title-first-prompt-llm/tests"))))

(defsystem "dsh.session.session-title-first-prompt-llm/tests"
  :description "FiveAM test suite for the first-prompt title provider port"
  :depends-on ("dsh.session.session-title-first-prompt-llm"
               "cordis"
               "dsh.core.session"
               "dsh.session.session-projection"
               "dsh.session.session-title"
               "dsh.session.session-title-llm"
               "dsh.core.agent-loop"
               "dsh.llm.llm"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.session.session-title-first-prompt-llm/tests '#:run-tests)))
