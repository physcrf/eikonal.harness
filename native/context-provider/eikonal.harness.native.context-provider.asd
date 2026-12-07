(defsystem "eikonal.harness.native.context-provider"
  :description "The RH1.3 context-provider protocol: named, budgeted prompt sections"
  :long-description
  "A small registry for editor context providers. Each provider has a name, a
priority, an optional per-provider token cap and a collector; the collector
answers a string (or a context-section) and the registry renders budgeted sections
in priority order. This is the protocol slice only: the editor providers and the
prompt-section wiring land later."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.context-provider/tests"))))

(defsystem "eikonal.harness.native.context-provider/tests"
  :description "FiveAM tests for the context-provider protocol"
  :depends-on ("eikonal.harness.native.context-provider"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.context-provider/tests
                          '#:run-tests)))
