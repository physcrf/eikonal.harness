(defsystem "eikonal.harness.sandbox.sandbox-local"
  :description "Common Lisp port of the harness local per-platform process-sandbox backend"
  :long-description
  "Port of @deepseek-ai/dsh-sandbox-local from TypeScript to Common Lisp.

LOCAL-SANDBOX-PROVIDER is the process-sandbox backend that confines commands and
their descendants on the host while sharing its kernel and filesystem.  It
registers as the `sandbox' service, wraps an exact argv under the mode's file
policy, and reports the selected runner's enforcement completeness, denial dialect,
and runner-failure rules — or fails closed with SANDBOX_UNAVAILABLE when no runner
is usable, so a command never runs unconfined.

Only the Linux rung is ported, and only its bubblewrap dialect: upstream's
PLATFORM-CHAINS names `bwrap` then a Landlock launcher on Linux, Seatbelt on
darwin, and a restricted-token runner on win32, and this port already does not
target Windows.  The Linux chain is therefore one candidate, which this port
probes anyway rather than selecting unprobed as upstream selects a sole candidate —
without the Landlock fallback, a bwrap that exists but cannot create a namespace
would otherwise be selected and only fail at spawn time.  The outcome upstream
reaches is preserved: a platform with no usable runner fails closed.  See
src/index.lisp for the deviations in full.

The source files are PACKAGE, ERRORS, PROFILES, INDEX.  PROFILES mirrors
upstream's `profiles.ts', the per-runner profile arguments; INDEX mirrors
`index.ts', the provider itself, and re-exports what PROFILES publishes."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis"
               "schemastery"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.util.values"
               ;; The caller's cancellation signal, checked before a runner probe.
               "eikonal.harness.util.timeout"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "profiles")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.sandbox.sandbox-local/tests"))))

(defsystem "eikonal.harness.sandbox.sandbox-local/tests"
  :description "FiveAM test suite for the local process-sandbox backend port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.sandbox.sandbox-local"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "profiles")
                             (:file "local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.sandbox.sandbox-local/tests '#:run-tests)))
