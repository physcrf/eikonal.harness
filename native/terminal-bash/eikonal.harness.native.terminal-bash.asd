(defsystem "eikonal.harness.native.terminal-bash"
  :description "The persistent bash PTY backend as a native service"
  :long-description
  "P3 migration of terminal/terminal-bash.  BASH-TERMINAL-BACKEND is still the
terminal seam's shell provider: it spawns the shared subprocess terminal primitive
on an interactive bash (confined by the resolved sandbox policy), wraps it in
LOCAL-PTY-SESSION, and registers the result under the configured backend type.  The
session owns bounded scrollback, a readiness contract built on bash's own OSC
prompt marker, terminal-protocol replies, and teardown.

The plugin tail becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.  The
terminal registry, the sandbox provider, the policy owner, the subprocess provider,
and the row's configuration are CONSTRUCTOR ARGUMENTS instead of context reads, and
the hosted composition rule resolves exactly the instances
+TERMINAL-BASH-INJECT+ names.  ACTIVATE validates the configuration and registers
the backend, keeping the registration's disposer; DEACTIVATE withdraws it in
reverse.  The owner-scoped sandbox-mode fence survives as a weak-key table whose
state holds the backend instance, so a reload refreshes the providers the fence
observes without a context lookup.

The components load in the order PACKAGE, ERRORS, CONFIG, BUFFER, SANITIZE,
PROTOCOL, SESSION, INDEX.  ERRORS comes first because it holds the condition
family the other files signal; BUFFER is the bounded scrollback that SESSION
fills, SANITIZE is the streaming control-sequence stripper, and PROTOCOL is the
narrow cursor/device-status responder that stands in for a full terminal
emulator, both of which SESSION feeds; INDEX is the backend, its service, and the
sandbox-mode fence.

@xterm/headless is not ported.  The original runs a full terminal emulator to
answer device-status queries and to keep cursor state; this port answers the
three queries an interactive bash actually issues and tracks a line-oriented
cursor itself, which is recorded in PROTOCOL.LISP and LOG.MD's §六."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.settings"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.terminal-bash/tests"))))

(defsystem "eikonal.harness.native.terminal-bash/tests"
  :description "FiveAM test suite for the native persistent shell PTY backend"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.native.terminal-bash"
               "eikonal.harness.native.terminal"

               "eikonal.harness.native.service"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads"
               "uiop"
               "eikonal.harness.native.host"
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
             (symbol-call '#:eikonal.harness.native.terminal-bash/tests '#:run-tests)))
