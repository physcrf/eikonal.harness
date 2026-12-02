(defsystem "eikonal.harness.native.working-directory"
  :description "One owner for each Session's effective directory, as a native service"
  :long-description
  "P3 migration of session/working-directory.  The SET/ENSURE/GET semantics, the
`workingDirectory' projection, the runtime-context contribution, and the
transition notice are unchanged; the filesystem, the projection registry, the
prompt registry, the registration context, and the host's warning sink become
constructor arguments, and the plugin tail becomes a native service whose
activate keeps every disposer and whose deactivate runs them in reverse.

The legacy package stays loaded: the native class specializes its accessors so a
consumer still importing the legacy operations keeps working while the tree row
is swapped, and the shared service-name constant is imported rather than
respelled.

The components load in the order PACKAGE, SUPPORT, ERRORS, PROJECTION, SERVICE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.fs"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.session.working-directory")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "support")
                             (:file "errors")
                             (:file "projection")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.working-directory/tests"))))

(defsystem "eikonal.harness.native.working-directory/tests"
  :description "FiveAM suite for the native working-directory service"
  :depends-on ("eikonal.harness.native.working-directory"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.native.agent"
               "eikonal.harness.core.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.working-directory/tests '#:run-tests)))
