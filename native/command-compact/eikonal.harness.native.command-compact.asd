(defsystem "eikonal.harness.native.command-compact"
  :description "The /compact command as a native service"
  :long-description
  "P3 migration of compaction/command-compact.  The command definition and its error
mapping are unchanged; the command registry and the compaction engine are injected."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.commands"
               "eikonal.harness.native.compaction"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.command-compact/tests"))))

(defsystem "eikonal.harness.native.command-compact/tests"
  :description "FiveAM suite for the native /compact command"
  :depends-on ("eikonal.harness.test-support.commands-testkit"
               "eikonal.harness.native.command-compact"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "command-compact"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.command-compact/tests '#:run-tests)))
