(defsystem "eikonal.harness.native.bash-sandbox"
  :description "The sandbox-consuming bash executor as a native service"
  :long-description
  "P3 migration of shell/bash-sandbox.  SANDBOX-BASH-EXECUTOR is still the
executor that wraps the exact local `bash -c' argv through the sandbox seam and
reports the selected mode, enforcement, and denial facts; a broken confinement
runner is still fail-closed (foreground calls throw SANDBOX_UNAVAILABLE, background
processes carry `runnerFailed'), and other provider rejections retain
stage-neutral local-executor semantics.

The plugin tail becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.  The
subprocess provider, the sandbox provider, the sandbox-policy service, and the
row's configuration are CONSTRUCTOR ARGUMENTS instead of context reads.  The class
implements the native shell seam's SHELL-RESOLVE, SHELL-RUN, SHELL-START, and
SHELL-SANDBOX-MODE generics directly instead of subclassing
EIKONAL.HARNESS.NATIVE.SHELL:SHELL-EXECUTOR, for the same reason SANDBOX-LOCAL
implements SANDBOX-CONFINE without inheriting the sandbox seam's provider: the
composition provides this instance under the shell seam's own key through the
compat adapter's `:provide' alist, and a second service activation would follow
from inheriting a service class.

The source executor extended `eikonal.harness.shell.bash-local' and inherited its
Cordis class.  A native service may not inherit that class, so the local mechanics
the sandbox wrap needs — the configuration schema, the resolved configuration, the
spawn spec, the foreground/background lifecycle, and the background process handle
— are carried here in CONFIG.LISP, PROCESS.LISP, and INDEX.LISP.  The sandbox
seam is still a legacy Cordis system, so it remains the protocol anchor this
service consumes until it migrates.  The sandbox-policy seam is now the native
EIKONAL.HARNESS.NATIVE.SANDBOX-POLICY service; this system imports its re-exported
protocol symbols, which are the legacy module's own.

The components load in the order PACKAGE, ERRORS, CONFIG, HELPERS, PROCESS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "uiop"
               "eikonal.harness.native.service"
               "eikonal.harness.native.shell"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "helpers")
                             (:file "process")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.bash-sandbox/tests"))))

(defsystem "eikonal.harness.native.bash-sandbox/tests"
  :description "FiveAM suite for the native sandbox-consuming bash executor"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.test-support.shell-testkit"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.native.bash-sandbox"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.test-support.sandbox-policy-testkit"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "helpers")
                             (:file "executor"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.bash-sandbox/tests '#:run-tests)))
