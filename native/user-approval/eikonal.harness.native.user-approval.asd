(defsystem "eikonal.harness.native.user-approval"
  :description "The approval capability seam as a native service"
  :long-description
  "P3 migration of interaction/user-approval.  The single owner of the
deployment's approval policy and of the ask/outcome audit pair is unchanged: the
request path applies the session policy before any answerer sees the question,
dispatches the composed answerers through the requesting agent's own carrier, and
logs both halves of the pair to the requesting session.

The registration context, the mandatory session-projection registry, the optional
prompt registry, and the row's configuration are CONSTRUCTOR ARGUMENTS, so no
body resolves a service through `cordis:context-get'.  The plugin tail becomes a
native service whose ACTIVATE registers the `approvalState' fold and the
request-time context while keeping every disposer, and whose DEACTIVATE runs them
in reverse.

This system owns the whole vocabulary the module publishes: the service key, the
two closed vocabularies with their schemas, the refusal family, the policy write
path, the projection definition, and the service protocol.  No legacy module
remains as an anchor; the native class answers the framework accessors the
protocol reads and keeps its own retained state handle.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.session-projection")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.user-approval/tests"))))

(defsystem "eikonal.harness.native.user-approval/tests"
  :description "FiveAM suite for the native approval service"
  :depends-on ("eikonal.harness.test-support.session-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "approval"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.user-approval/tests '#:run-tests)))
