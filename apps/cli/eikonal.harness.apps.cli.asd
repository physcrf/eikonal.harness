(defsystem "eikonal.harness.apps.cli"
  :description "Common Lisp port of the dsh launcher's argument parsing"
  :long-description
  "Port of @deepseek-ai/dsh's args module: profile selection, patch overlays, the config
dumps, and the plugin forwarder, with the rule that the launcher's own flags end at the
first token it does not know.

DUMP-SCHEMA.LISP prints the profile's configuration schema document.

Not ported: Commander, booting a profile, and the config-tree dump printer.

Components load in the order PACKAGE, ARGS, DUMP-SCHEMA."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.boot.app-boot" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "args")
                             (:file "dump-schema"))))
  :in-order-to ((test-op (test-op "eikonal.harness.apps.cli/tests"))))

(defsystem "eikonal.harness.apps.cli/tests"
  :description "FiveAM test suite for the launcher argument parser"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.apps.cli" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.apps.cli/tests '#:run-tests)))
