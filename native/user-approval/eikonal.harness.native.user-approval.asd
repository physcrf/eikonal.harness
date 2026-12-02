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

The legacy module remains a dependency as the protocol anchor: this package
imports and re-exports its service-name constant, its two closed vocabularies,
and its refusal family, so a consumer under either spelling resolves one key, one
value, one class.  The native class names its retained state handle with the
legacy internal %STATE-HANDLE accessor and specializes CORDIS:SERVICE-CTX and
CORDIS:SERVICE-CONFIG on itself, which lets either spelling of the protocol run
over either class while the tree row is still the source plugin.  Those anchors
go away when the row is swapped and the source system retires.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.interaction.user-approval")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.user-approval/tests"))))

(defsystem "eikonal.harness.native.user-approval/tests"
  :description "FiveAM suite for the native approval service"
  :depends-on ("eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.core.session"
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
