(defsystem "eikonal.harness.schedule.tool-schedule"
  :description "Common Lisp port of the Schedule tools' schema and validation"
  :long-description
  "Port of @deepseek-ai/dsh-tool-schedule's decision half from TypeScript to Common Lisp.

VALIDATE.LISP is the refusal taxonomy, the create and update argument checks, the
timing change an update carries, and the delegated-caller refusal.  SCHEMA.LISP is the
four tools' parameter maps.

TOOLS.LISP registers the four tools over a supplied service, with WIRE.LISP translating
the parameter maps into the wire schema `DEFINE-TOOL` compiles.  See log.md.

Components load in the order PACKAGE, VALIDATE, SCHEMA, WIRE, TOOLS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "cordis" "eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.core.agent" "eikonal.harness.core.tools" "eikonal.harness.schedule.schedule" "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "validate")
                             (:file "schema")
                             (:file "wire")
                             (:file "tools")
                             (:file "host-tools"))))
  :in-order-to ((test-op (test-op "eikonal.harness.schedule.tool-schedule/tests"))))

(defsystem "eikonal.harness.schedule.tool-schedule/tests"
  :description "FiveAM test suite for the Schedule tools' decision layer"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.schedule.tool-schedule" "fiveam" "eikonal.harness.util.json")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "host-tools"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.schedule.tool-schedule/tests '#:run-tests)))
