(defsystem "eikonal.harness.feedback.command-feedback"
  :description "Common Lisp port of the harness session-feedback command and Host Remote"
  :long-description
  "Port of @deepseek-ai/dsh-command-feedback from TypeScript to Common Lisp.

Session feedback: the `feedback/record' event, its command-independent producer
RECORD-FEEDBACK, the `sessionFeedback' Host Remote a product surface records
through, and the human-facing `/feedback' command.  Recording appends one
authoritative log-only event and does not start model work.

See src/index.lisp for the deviations, chief among them the Typert Remote face
being replaced by an ordinary service and its plain SESSION-FEEDBACK-RECORD
entry point, and the empty `{}' payload being EIKONAL.HARNESS.UTIL.JSON's +EMPTY-OBJECT+
rather than a plist (whose empty spelling is NIL, which is JSON false here).

The components load in the order PACKAGE, INDEX, which is upstream's own: the
package is one module of two source files, and `types.ts' has no runtime content.
The original's `loader-composition.spec.ts' drives the whole cordis Loader over a
written YAML config and an injected module map; that machinery belongs to
`cordis-loader', which this checkout tests at its own level, and the same
assembled command plane is exercised here by mounting the plugin in-context."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "eikonal.harness.native.commands"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.identity.anonymous-user-id"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.feedback.command-feedback/tests"))))

(defsystem "eikonal.harness.feedback.command-feedback/tests"
  :description "FiveAM test suite for the session-feedback port"
  :depends-on ("eikonal.harness.test-support.commands-testkit"
               "eikonal.harness.feedback.command-feedback"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.core.agent"
               "eikonal.harness.native.commands"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.home-paths"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.feedback.command-feedback/tests '#:run-tests)))
