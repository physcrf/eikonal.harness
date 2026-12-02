(defsystem "eikonal.harness.native.terminal"
  :description "The owner-scoped persistent PTY session seam as a native service"
  :long-description
  "P3 migration of terminal/terminal.  TERMINAL-SESSION-SERVICE is the seam's one
implementation: an in-process registry for replaceable PTY backends and
exact-Agent sessions, where a backend owns terminal mechanics while the service
owns ids, publication, authorization, and awaited cleanup.  The `cordis:defservice'
tail becomes a plain DEFINE-SERVICE class that is not a `cordis:service': the
agent registry is a constructor argument, and ACTIVATE resets the registry while
DEACTIVATE disposes every session and owner cleanup in reverse.

Every name in the seam is authored here: +TERMINALS-SERVICE-NAME+, the backend,
session, and send-operation classes, the vocabulary readers, the snapshot and
signal vocabulary, and the refusal family.  The retired
EIKONAL.HARNESS.TERMINAL.TERMINAL package is no longer a dependency, so there is
one spelling of the key a consumer resolves and the conditions a provider
signals.

The components load in the order PACKAGE, ERRORS, VOCABULARY, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.terminal/tests"))))

(defsystem "eikonal.harness.native.terminal/tests"
  :description "FiveAM test suite for the native PTY session seam"
  :depends-on ("eikonal.harness.native.terminal"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.terminal/tests '#:run-tests)))
