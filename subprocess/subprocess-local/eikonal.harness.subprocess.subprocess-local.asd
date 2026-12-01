(defsystem "eikonal.harness.subprocess.subprocess-local"
  :description "Common Lisp port of the harness local subprocess backend"
  :long-description
  "Port of @deepseek-ai/dsh-subprocess-local from TypeScript to Common Lisp.

LOCAL-SUBPROCESS-RUNTIME is the subprocess provider that runs in the host's own
execution world: POSIX executable lookup, process-group managed ranges with raw or
collected stdio, credential-scrubbed child environments, and one termination
ladder per range.  It registers as the `subprocess' service.

The components load in the order PACKAGE, ERRORS, COLLECT, SPAWN, INDEX.  ERRORS
comes first because it holds the condition family the other files signal; COLLECT
is the bounded tail collector and the private spill directory, which the launch
reads; SPAWN is the process plumbing; INDEX is the service that wires it to the
framework.

Only the fallback containment path is ported.  The original selects between a
Linux user scope, a Windows job, and a detached process group, and the runner
family that gives the first two their kernel-enumerable container has no
counterpart here; src/spawn.lisp records what that costs and what is left in its
place.

The PTY launch (SUBPROCESS-SPAWN-TERMINAL) lives in TERMINAL.LISP, INSPECTOR.LISP,
and SHELL-ACTIVITY.LISP: it allocates a real pty, gives the child a controlling
terminal through util-linux's `setsid -c -w', reads `/proc' for the foreground
group and activity facts the runner family would otherwise supply, and manages
the shell's own session as its termination range."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "eikonal.harness.subprocess.subprocess" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "collect")
                             (:file "spawn")
                             (:file "inspector")
                             (:file "shell-activity")
                             (:file "index")
                             (:file "terminal"))))
  :in-order-to ((test-op (test-op "eikonal.harness.subprocess.subprocess-local/tests"))))

(defsystem "eikonal.harness.subprocess.subprocess-local/tests"
  :description "FiveAM test suite for the local subprocess backend port"
  :depends-on ("eikonal.harness.subprocess.subprocess-local"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "resolve")
                             (:file "spawn")
                             (:file "collect")
                             (:file "terminal")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.subprocess.subprocess-local/tests '#:run-tests)))
