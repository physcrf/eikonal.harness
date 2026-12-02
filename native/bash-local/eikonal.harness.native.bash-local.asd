(defsystem "eikonal.harness.native.bash-local"
  :description "The unconfined local bash executor as a native service"
  :long-description
  "P3 migration of shell/bash-local.  LOCAL-BASH-EXECUTOR is still the provider
that runs public commands as `bash -c' over the subprocess seam, and the
mechanics are unchanged: command defaulting, deadlines and cause classification,
the model-friendly terminal environment, managed SIGTERM→SIGKILL escalation, and
the model-facing stdout/stderr merge for background reads.

The plugin tail becomes a plain EIKONAL.HARNESS.NATIVE.SERVICE service.  The
subprocess provider, the optional settings provider, the registration context,
and the row's configuration are CONSTRUCTOR ARGUMENTS instead of context reads.
The class implements the native shell seam's SHELL-RESOLVE, SHELL-RUN, and
SHELL-START generics directly instead of subclassing
EIKONAL.HARNESS.NATIVE.SHELL:SHELL-EXECUTOR, because the composition provides
this instance under the shell seam's own key through the compat adapter's
`:provide' alist, and a second service activation would follow from inheriting a
service class.

The resolved configuration is the sourced one, as before: the composition entry
is validated once at construction and the optional `bash' settings section is
layered over it when a settings provider is injected.  The section is registered
on the registration context at ACTIVATE and withdrawn at DEACTIVATE, so the
executor owns the namespace's lifetime rather than leaving it to a Cordis
injection fiber.  Configuration keys are hyphenated, and the schema is a plain
schema object rather than the source's DEFCONFIG view.

The components load in the order PACKAGE, ERRORS, CONFIG, PROCESS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "uiop"
               "eikonal.harness.native.service"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "process")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.bash-local/tests"))))

(defsystem "eikonal.harness.native.bash-local/tests"
  :description "FiveAM suite for the native unconfined bash executor"
  :depends-on ("eikonal.harness.native.bash-local"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.native.settings"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.test-support.shell-testkit"
               "eikonal.harness.test-support.subprocess-testkit"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "executor")
                             (:file "settings"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.bash-local/tests '#:run-tests)))
