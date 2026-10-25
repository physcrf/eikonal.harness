(defsystem "eikonal.harness.api.remote-access"
  :description "Common Lisp port of the remote access decisions"
  :long-description
  "Port of @deepseek-ai/dsh-api-remote-access's decision half: canonical principal
identity, resource and action equality, the access decision, the opening snapshot, and
the frames a changed snapshot produces.

Not ported: the Gateway, the policy registry's effect lifecycle, and the snapshot
stream carrier.

Components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.api.remote-access/tests"))))

(defsystem "eikonal.harness.api.remote-access/tests"
  :description "FiveAM test suite for the remote access port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.api.remote-access" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.api.remote-access/tests '#:run-tests)))
