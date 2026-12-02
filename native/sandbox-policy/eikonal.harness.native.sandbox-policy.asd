(defsystem "eikonal.harness.native.sandbox-policy"
  :description "The sandbox policy home as a native service"
  :long-description
  "P3 migration of sandbox/sandbox-policy, completed by retiring the source
system.  The module is the single owner of the deployment's sandbox fallbacks
plus per-session resolution: the file-effect mode, the `workspace-write' root, and
the override kit (the `sandbox/mode' event, its fold, and its write path).  Before
each agent request it also contributes the resolved policy to the cache-safe
runtime-context snapshot.

The Cordis DEFSERVICE becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.
The projection registry, the optional prompt registry, the row's configuration,
and the registration context are CONSTRUCTOR ARGUMENTS, so no body resolves a
service through `cordis:context-get'; ACTIVATE registers the mode fold and the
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
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.json"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "session-mode")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.sandbox-policy/tests"))))

(defsystem "eikonal.harness.native.sandbox-policy/tests"
  :description "FiveAM suite for the native sandbox policy service"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.system-prompt"
               "cordis"
               "uiop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "policy"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.sandbox-policy/tests
                          '#:run-tests)))
