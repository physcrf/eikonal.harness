(defsystem "eikonal.harness.native.subprocess-local"
  :description "The local subprocess backend as a native service"
  :long-description
  "P3 migration of subprocess/subprocess-local.  LOCAL-SUBPROCESS-RUNTIME is
still the provider that runs in the host's own execution world: POSIX executable
lookup, process-group managed ranges with raw or collected stdio, credential-
scrubbed child environments, and one termination ladder per range.

The plugin tail becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.  The
original has no configuration, so the only constructor argument beyond the
service protocol's own is INTERNALS, the test seam whose one member is
`:SPILL-DIR'.  ACTIVATE registers the host-exit hook; DEACTIVATE terminates and
joins every live managed process and then removes the hook, in the order the
source's context effect has.  The class implements the seam's
SUBPROCESS-RESOLVE-EXECUTABLE, SUBPROCESS-TERMINAL-ENVIRONMENT,
SUBPROCESS-SPAWN, and SUBPROCESS-SPAWN-TERMINAL generics directly instead of
subclassing the seam's SUBPROCESS-RUNTIME, which is a `cordis:service': the
composition provides this instance under
EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS:+SUBPROCESS-SERVICE-NAME+ through the
compat adapter's `:provide' alist.  The legacy
`eikonal.harness.subprocess.subprocess' system therefore remains the protocol
anchor — it supplies the generics, the vocabulary, and the typed refusal — until
the seam itself migrates.

Only the fallback containment path is ported.  The original selects between a
Linux user scope, a Windows job, and a detached process group, and the runner
family that gives the first two their kernel-enumerable container has no
counterpart here; src/spawn.lisp records what that costs and what is left in its
place.

The components load in the order PACKAGE, ERRORS, COLLECT, SPAWN, INSPECTOR,
SHELL-ACTIVITY, INDEX, TERMINAL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.timeout"
               "uiop")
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.subprocess-local/tests"))))

(defsystem "eikonal.harness.native.subprocess-local/tests"
  :description "FiveAM suite for the native local subprocess backend"
  :depends-on ("eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam"
               "uiop")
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
             (symbol-call '#:eikonal.harness.native.subprocess-local/tests '#:run-tests)))
