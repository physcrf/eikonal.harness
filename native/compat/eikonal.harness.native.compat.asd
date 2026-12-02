(defsystem "eikonal.harness.native.compat"
  :description "The native/cordis bridge used during the migration"
  :long-description
  "P1 of docs/native-roadmap.md: the two containers coexist until P3 deletes
cordis, so the bridge lives in one system and nowhere else.

NATIVE-CONTEXT-PLUGIN mounts native services into a cordis tree; their names
become cordis services.  CORDIS-CONTEXT-SERVICE mounts cordis plugins into a
native context; the cordis context stays reachable for native consumers.  Each
adapter owns the lifecycle of what it mounts, so neither side is left
half-started."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "compat"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.compat/tests"))))

(defsystem "eikonal.harness.native.compat/tests"
  :description "FiveAM suite for the native/cordis bridge"
  :depends-on ("eikonal.harness.test-support.tools-testkit"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.tool-todo"
               "eikonal.harness.native.fs-observation"
               "eikonal.harness.util.test-support"
               "cordis"
               "eikonal.harness.core.scope"
               "eikonal.harness.test-support.session-projection-testkit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.compat/tests '#:run-tests)))
