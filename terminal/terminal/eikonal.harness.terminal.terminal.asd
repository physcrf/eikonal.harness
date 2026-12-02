(defsystem "eikonal.harness.terminal.terminal"
  :description "Common Lisp port of the harness owner-scoped persistent PTY session seam"
  :long-description
  "Port of @deepseek-ai/dsh-terminal from TypeScript to Common Lisp.

TERMINAL-SESSION-SERVICE is the seam's one implementation, registered as the
`terminals' service: an in-process registry for replaceable PTY backends and
exact-Agent sessions, where a backend owns terminal mechanics while the service
owns ids, publication, authorization, and awaited cleanup.

The components load in the order PACKAGE, ERRORS, VOCABULARY, INDEX.  ERRORS
comes first because it holds the condition family and the stand-in every
unimplemented member signals; VOCABULARY follows because the backend, session,
and operation classes it declares carry the members that stand-in reports; INDEX
is the registry that mints ids and fences every operation to one exact owner.

`dsh-agent' is a dependency because ownership IS the agent: the registry reads
AGENT-ID and AGENT-CTX, and the owner-cleanup effect is installed on the owner's
own scope.  `dsh-util-timeout' is a dependency because a spawn reads a caller's
cancellation signal rather than merely naming its type.  The original's
`dsh-brand' peer is not one: it supplies the phantom type behind
`TerminalSessionId', which a Common Lisp string does not need."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "eikonal.harness.native.agent" "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.terminal.terminal/tests"))))

(defsystem "eikonal.harness.terminal.terminal/tests"
  :description "FiveAM test suite for the PTY session seam port"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.terminal.terminal"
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
             (symbol-call '#:eikonal.harness.terminal.terminal/tests '#:run-tests)))
