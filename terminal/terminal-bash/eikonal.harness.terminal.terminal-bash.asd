(defsystem "eikonal.harness.terminal.terminal-bash"
  :description "Common Lisp port of the harness persistent shell PTY backend"
  :long-description
  "Port of @deepseek-ai/dsh-terminal-bash from TypeScript to Common Lisp.

BASH-TERMINAL-BACKEND is the terminal seam's only shell provider: it spawns the
shared subprocess terminal primitive on an interactive bash (confined by the
shared sandbox policy), wraps it in LOCAL-PTY-SESSION, and registers the result
under the configured backend type.  The session owns bounded scrollback, a
readiness contract built on bash's own OSC prompt marker, terminal-protocol
replies, and teardown.

The components load in the order PACKAGE, ERRORS, CONFIG, BUFFER, SANITIZE,
PROTOCOL, SESSION, INDEX.  ERRORS comes first because it holds the condition
family the other files signal; BUFFER is the bounded scrollback that SESSION
fills, SANITIZE is the streaming control-sequence stripper, and PROTOCOL is the
narrow cursor/device-status responder that stands in for a full terminal
emulator, both of which SESSION feeds; INDEX is the plugin that wires the backend
into the framework.

Three dependencies are new relative to the terminal seam: the subprocess seam's
terminal primitive (`subprocess-spawn-terminal' and the terminal handle), the
sandbox seam and its policy owner (a confined launch), and the session-projection
registry (the `sandboxMode' fold the mode fence reads).  `dsh-core-session' is a
dependency for the session-event readers the fence matches on, and
`dsh-util-timeout' for the caller's cancellation signal.

@xterm/headless is not ported.  The original runs a full terminal emulator to
answer device-status queries and to keep cursor state; this port answers the
three queries an interactive bash actually issues and tracks a line-oriented
cursor itself, which is recorded in PROTOCOL.LISP and LOG.MD's §六."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads"
               "eikonal.harness.native.settings")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "buffer")
                             (:file "sanitize")
                             (:file "protocol")
                             (:file "session")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.terminal.terminal-bash/tests"))))

(defsystem "eikonal.harness.terminal.terminal-bash/tests"
  :description "FiveAM test suite for the persistent shell PTY backend port"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.terminal.terminal-bash"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "sanitize")
                             (:file "protocol")
                             (:file "config")
                             (:file "buffer")
                             (:file "session")
                             (:file "backend")
                             (:file "local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.terminal.terminal-bash/tests '#:run-tests)))
