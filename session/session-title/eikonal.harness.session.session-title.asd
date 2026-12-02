(defsystem "eikonal.harness.session.session-title"
  :description "Common Lisp port of the harness log-backed session-title service"
  :long-description
  "Port of @deepseek-ai/dsh-session-title from TypeScript to Common Lisp.

The service gives each session a durable title from the first eligible human
message (a deterministic fallback), an optional registered provider, or an
explicit user rename.  Every accepted revision is one log-only `session/title`
event, so a title survives replay, resume, and fork exactly like any other session
event and never enters the model surface.  Two projection units serve it: the
client-visible `title` string and the host-only `titleInput` aggregate.

See src/index.lisp for the deviations, chief among them the provider call being
synchronous (the port has no event loop), automatic work draining at the model
request rather than on a microtask, and the companion invariant plugin having no
counterpart because it needs DSH-INVARIANTS.

The components load in the order PACKAGE, ERRORS, NORMALIZE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on (
               "alexandria" "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "normalize")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-title/tests"))))

(defsystem "eikonal.harness.session.session-title/tests"
  :description "FiveAM test suite for the session-title service port"
  :depends-on (
               "eikonal.harness.test-support.llm-testkit" "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.session.session-title"
               "cordis"
               "schemastery"
               "eikonal.harness.core.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-title/tests '#:run-tests)))
