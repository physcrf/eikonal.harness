(defsystem "eikonal.harness.native.sandbox-policy"
  :description "The sandbox policy home as a native service"
  :long-description
  "Port of sandbox/sandbox-policy, completed by retiring the source
system.  The module is the single owner of the deployment's sandbox fallbacks
plus per-session resolution: the file-effect mode, the `workspace-write' root, and
the override kit (the `sandbox/mode' event, its fold, and its write path).  Before
each agent request it also contributes the resolved policy to the cache-safe
runtime-context snapshot.

The upstream DEFSERVICE becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.
The projection registry, the optional prompt registry, the row's configuration,
and the registration context are CONSTRUCTOR ARGUMENTS, so no body resolves a
service through a context lookup; ACTIVATE registers the mode fold and the
request-time context and keeps every disposer, and DEACTIVATE runs them in
reverse.

Everything the source module published is owned here: the service key
(+SANDBOX-POLICY-SERVICE-NAME+), the closed mode vocabulary (+SANDBOX-MODES+),
the three readers, the resolution protocol, and the refusal family.  There is no
remaining protocol bridge or anchor system: every consumer imports these names
from this package.

The components load in the order PACKAGE, ERRORS, SESSION-MODE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.json"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.util.timeout"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "session-mode")
                             (:file "index")
                             (:file "local-package")
                             (:file "local-errors")
                             (:file "local-profiles")
                             (:file "local-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.sandbox-policy/tests"))))

(defsystem "eikonal.harness.native.sandbox-policy/tests"
  :description "FiveAM suite for the native sandbox policy service"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.sandbox-policy"

               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.host"
               "uiop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "policy")
                             ;; RF1.2: the sandbox-local sub-module's cases were
                             ;; only present as files; the system never compiled
                             ;; them, so the network-isolation suite had no
                             ;; executed evidence (2026-12-07 review).
                             (:file "local-test-package")
                             (:file "local-test-suite")
                             (:file "local-test-profiles")
                             (:file "local-test-local"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.sandbox-policy/tests
                          '#:run-tests)
             (symbol-call '#:eikonal.harness.native.sandbox-local/tests
                          '#:run-tests)))
