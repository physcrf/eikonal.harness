(defsystem "eikonal.harness.native.open-in-app"
  :description "Common Lisp port of the open-in-app resolver's expansion and registry dump"
  :long-description
  "Port of @deepseek-ai/dsh-open-in-app's pure half: template expansion for a launcher
candidate, registry value expansion, and the `reg.exe query /s' dump parser.

Not ported (yet): the catalog, the platform probes, the launch itself, and the HTTP route.

Components load in the order PACKAGE, RESOLVER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.workspace-path")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "resolver"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.open-in-app/tests"))))

(defsystem "eikonal.harness.native.open-in-app/tests"
  :description "FiveAM test suite for the open-in-app resolver"
  :depends-on ("eikonal.harness.native.open-in-app" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.open-in-app/tests '#:run-tests)))
