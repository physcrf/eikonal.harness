(defsystem "eikonal.harness.native.workspace"
  :description "The workspace family, folded into one system"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop" "eikonal.harness.util.json" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.native.service" "eikonal.harness.native.session" "eikonal.harness.native.agent" "eikonal.harness.native.llm" "eikonal.harness.native.fs" "eikonal.harness.util.workspace-path" "eikonal.harness.util.timeout" "eikonal.harness.native.session-projection" "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "workspace-package")
                             (:file "workspace-paths")
                             (:file "workspace-entity")
                             (:file "workspace-spec")
                             (:file "workspace-changes-package")
                             (:file "workspace-changes-numstat")
                             (:file "workspace-changes-paths")
                             (:file "working-directory-package")
                             (:file "working-directory-support")
                             (:file "working-directory-errors")
                             (:file "working-directory-projection")
                             (:file "working-directory-service")))))
