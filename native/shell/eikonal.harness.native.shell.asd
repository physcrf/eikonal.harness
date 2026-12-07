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

;;;; RH2.6: bash-local tests; the package lives in native/shell/src, so this suite is a
;;;; secondary system of eikonal.harness.native.shell.
(defsystem "eikonal.harness.native.shell/bash-local/tests"
  :description "FiveAM suite for the native unconfined bash executor"
  :depends-on ("eikonal.harness.native.shell"

               "eikonal.harness.native.service"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "bash-local"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "executor")
                                           (:file "settings")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.bash-local/tests '#:run-tests)))

;;;; RH2.6: bash-sandbox tests; the package lives in native/shell/src, so this suite is a
;;;; secondary system of eikonal.harness.native.shell.
(defsystem "eikonal.harness.native.shell/bash-sandbox/tests"
  :description "FiveAM suite for the native sandbox-consuming bash executor"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.shell"

               "eikonal.harness.native.service"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "bash-sandbox"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "helpers")
                                           (:file "executor")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.bash-sandbox/tests '#:run-tests)))

;;;; RH2.6: shell-env tests; the package lives in native/shell/src, so this suite is a
;;;; secondary system of eikonal.harness.native.shell.
(defsystem "eikonal.harness.native.shell/shell-env/tests"
  :description "FiveAM suite for the native shell environment registry"
  :depends-on ("eikonal.harness.native.shell"

               "eikonal.harness.util.test-support"
               "eikonal.harness.util.workspace-path"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "shell-env"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "registry")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.shell-env/tests '#:run-tests)))

;;;; RH2.6: terminal tests; the package lives in native/shell/src, so this suite is a
;;;; secondary system of eikonal.harness.native.shell.
(defsystem "eikonal.harness.native.shell/terminal/tests"
  :description "FiveAM test suite for the native PTY session seam"
  :depends-on ("eikonal.harness.native.shell"
               "eikonal.harness.test-support"

               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "terminal"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "service")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.terminal/tests '#:run-tests)))

;;;; RH2.6: terminal-bash tests; the package lives in native/shell/src, so this suite is a
;;;; secondary system of eikonal.harness.native.shell.
(defsystem "eikonal.harness.native.shell/terminal-bash/tests"
  :description "FiveAM test suite for the native persistent shell PTY backend"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.test-support"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell"

               "eikonal.harness.native.service"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads"
               "uiop"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "terminal-bash"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "sanitize")
                                           (:file "protocol")
                                           (:file "config")
                                           (:file "buffer")
                                           (:file "session")
                                           (:file "backend")
                                           (:file "local")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.terminal-bash/tests '#:run-tests)))

;;;; RH2.6: the shell tests .asd folded into the source system.
(defsystem "eikonal.harness.native.shell/tests"
  :description "FiveAM suite for the native bash execution seam"
  :depends-on ("eikonal.harness.native.shell"
               "eikonal.harness.native.host"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service")
                             (:file "render"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.shell/tests '#:run-tests)))
