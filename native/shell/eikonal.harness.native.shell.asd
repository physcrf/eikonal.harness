(defsystem "eikonal.harness.native.shell"
  :description "The shell/terminal family, folded into one system"
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.service" "eikonal.harness.native.subprocess" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.util.workspace-path" "eikonal.harness.native.agent" "eikonal.harness.native.session" "eikonal.harness.util.timeout" "eikonal.harness.native.sandbox" "eikonal.harness.native.sandbox-policy" "eikonal.harness.native.settings" "eikonal.harness.util.threads" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "shell-package")
                             (:file "shell-errors")
                             (:file "shell-vocabulary")
                             (:file "shell-render")
                             (:file "shell-index")
                             (:file "shell-env-package")
                             (:file "shell-env-errors")
                             (:file "shell-env-index")
                             (:file "terminal-package")
                             (:file "terminal-errors")
                             (:file "terminal-vocabulary")
                             (:file "terminal-index")
                             (:file "terminal-bash-package")
                             (:file "terminal-bash-errors")
                             (:file "terminal-bash-config")
                             (:file "terminal-bash-buffer")
                             (:file "terminal-bash-sanitize")
                             (:file "terminal-bash-protocol")
                             (:file "terminal-bash-session")
                             (:file "terminal-bash-index")
                             (:file "bash-local-package")
                             (:file "bash-local-errors")
                             (:file "bash-local-config")
                             (:file "bash-local-process")
                             (:file "bash-local-index")
                             (:file "bash-sandbox-package")
                             (:file "bash-sandbox-errors")
                             (:file "bash-sandbox-config")
                             (:file "bash-sandbox-helpers")
                             (:file "bash-sandbox-process")
                             (:file "bash-sandbox-index")))))
