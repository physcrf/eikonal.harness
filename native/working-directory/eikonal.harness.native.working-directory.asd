(defsystem "eikonal.harness.native.working-directory"
  :description "One owner for each Session's effective directory, as a native service"
  :long-description
  "The retired session/working-directory's home.  The SET/ENSURE/GET semantics, the
`workingDirectory' projection, the runtime-context contribution, and the
transition notice are unchanged; the filesystem, the projection registry, the
prompt registry, the registration context, and the host's warning sink become
constructor arguments, and the plugin tail becomes a native service whose
activate keeps every disposer and whose deactivate runs them in reverse.

Everything the source module published is owned here: the service key, the
projection key, the operations, the accessors, and the refusal family.  There is
no anchor system and no protocol bridge: every consumer imports these names from
this package.

The components load in the order PACKAGE, SUPPORT, ERRORS, PROJECTION, SERVICE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.host"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.fs"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.system-prompt")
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
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.working-directory"

               "eikonal.harness.native.fs"
               "eikonal.harness.native.fs-local"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.test-support.agent-loop-testkit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.working-directory/tests '#:run-tests)))
