(defsystem "eikonal.harness.session.session-title-llm"
  :description "Common Lisp port of the shared model-backed session-title policy"
  :long-description
  "Port of @deepseek-ai/dsh-session-title-llm from TypeScript to Common Lisp.

The shared route, framing, timeout, assembly, and validation policy both shipped
model-backed title providers use: one auxiliary model call over the eligible human
messages, framed as JSON so user text cannot break the structural delimiters,
bounded by bytes, output tokens, and one end-to-end deadline, and accepted only
when the terminal finish is a plain stop with text and no tool call.

See src/index.lisp for the deviations, chief among them the call being synchronous
and the deadline being this port's abort signal in seconds.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-title"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-title-llm/tests"))))

(defsystem "eikonal.harness.session.session-title-llm/tests"
  :description "FiveAM test suite for the shared model-backed title policy port"
  :depends-on (
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.util.test-support"
               "eikonal.harness.session.session-title-llm"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.session.session-title"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-title-llm/tests '#:run-tests)))
