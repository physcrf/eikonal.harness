(defsystem "eikonal.harness.native.sandbox-local"
  :description "The local per-platform process-sandbox backend as a native service"
  :long-description
  "P3 migration of sandbox/sandbox-local.  LOCAL-SANDBOX-PROVIDER is still the
Linux bubblewrap backend that confines commands and their descendants on the host
while sharing its kernel and filesystem: it selects this platform's runner once,
wraps an exact argv under the mode's file policy, and reports the selected
runner's enforcement completeness, denial dialect, and runner-failure rules — or
fails closed with SANDBOX_UNAVAILABLE when no runner is usable, so a command never
runs unconfined.

The plugin tail becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.  The row's
configuration is a constructor argument; ACTIVATE resolves it (the schema defaults
plus the custom-runner/signature pairing and the probe bound) and fixes the
provider's settings; DEACTIVATE releases nothing because the bubblewrap rung owns
no registration.  The class implements the sandbox seam's SANDBOX-CONFINE generic
directly instead of subclassing the seam's SANDBOX-PROVIDER, which is a
`cordis:service': the composition provides this instance under
EIKONAL.HARNESS.SANDBOX.SANDBOX:+SANDBOX-SERVICE-NAME+ through the compat
adapter's `:provide' alist.  The legacy `eikonal.harness.sandbox.sandbox' system
therefore remains the protocol anchor — it supplies the generic and the
fail-closed condition — until the seam itself migrates.

The components load in the order PACKAGE, ERRORS, PROFILES, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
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
  :in-order-to ((test-op (test-op "eikonal.harness.native.sandbox-local/tests"))))

(defsystem "eikonal.harness.native.sandbox-local/tests"
  :description "FiveAM suite for the native local process-sandbox backend"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.sandbox-local"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.native.llm"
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
             (symbol-call '#:eikonal.harness.native.sandbox-local/tests
                          '#:run-tests)))
