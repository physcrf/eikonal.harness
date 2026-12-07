(defsystem "eikonal.harness.native.spill"
  :description "The spill family, folded into one system"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service" "alexandria" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.util.crypto" "eikonal.harness.native.fs" "eikonal.harness.util.output-retention" "eikonal.harness.native.llm" "eikonal.harness.native.token-meter" "eikonal.harness.native.session" "eikonal.harness.native.agent" "eikonal.harness.native.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "spill-package")
                             (:file "spill-errors")
                             (:file "spill-spill")
                             (:file "spill-local-package")
                             (:file "spill-local-store")
                             (:file "spill-local-cleanup")
                             (:file "spill-local-index")
                             (:file "spill-policy-package")
                             (:file "spill-policy-notice")
                             (:file "spill-policy-retention")
                             (:file "spill-policy-index")))))
