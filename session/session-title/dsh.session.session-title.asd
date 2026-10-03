(defsystem "dsh.session.session-title"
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
  :depends-on ("cordis"
               "schemastery"
               "dsh.core.session"
               "dsh.session.session-projection"
               "dsh.llm.llm"
               "dsh.util.values"
               "dsh.util.timeout"
               "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "normalize")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.session.session-title/tests"))))

(defsystem "dsh.session.session-title/tests"
  :description "FiveAM test suite for the session-title service port"
  :depends-on ("dsh.session.session-title"
               "cordis"
               "schemastery"
               "dsh.core.session"
               "dsh.session.session-projection"
               "dsh.core.agent-loop"
               "dsh.llm.llm"
               "dsh.util.values"
               "dsh.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.session.session-title/tests '#:run-tests)))
