(defsystem "eikonal.harness.experimental.native-probe"
  :description "D2 probe: one tool written without the plugin/service framework"
  :long-description
  "The 500-line probe the deepening roadmap calls for: a native todo_write whose
schema and argument predicate are compiled at macroexpansion time, whose context is
a struct, and whose tool is a CLOS class with one generic method.  It uses no
DEFSERVICE, no DEFPLUGIN-CLASS, and no SCHEMASTERY; the model boundary is still a
JSON Schema object.

This system does not replace TODO/TOOL-TODO and registers nothing into a
composition.  Its suite measures the authoring surface; see docs/native-probe.md."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.native-probe/tests"))))

(defsystem "eikonal.harness.experimental.native-probe/tests"
  :description "FiveAM suite for the D2 native tool probe"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.native-probe"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.native-probe/tests '#:run-tests)))
