(defsystem "eikonal.harness.native.shell"
  :description "The bash execution capability seam as a native service"
  :long-description
  "P3 migration of shell/shell, and the retirement of the legacy package.  The
request, spec, result, process, and captured output vocabulary, the exit-status
marker parser, the refusal family, and the three execution generic functions are
authored here; the Cordis service tail becomes SHELL-EXECUTOR, a plain
DEFINE-SERVICE class that is not a `cordis:service'.  The seam has no service
dependencies of its own, so the constructor takes only the native service's own
name and the class keeps the disposer list its ACTIVATE resets and its
DEACTIVATE runs in reverse.

Every name in the seam is authored here: +SHELL-SERVICE-NAME+,
+SHELL-SETTINGS-NAMESPACE+, SHELL-ERROR and UNIMPLEMENTED-OPERATION-ERROR, the
vocabulary readers, the exit-status parser, the process class and accessors, and
the four protocol generics.  The retired EIKONAL.HARNESS.SHELL.SHELL package is
no longer a dependency, so there is one spelling of the key a consumer resolves,
the condition a provider signals, and the operations every provider implements.
The two-way bridge is gone with the legacy package.

The components load in the order PACKAGE, ERRORS, VOCABULARY, RENDER, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.subprocess.subprocess")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "render")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.shell/tests"))))

(defsystem "eikonal.harness.native.shell/tests"
  :description "FiveAM test suite for the native bash execution seam"
  :depends-on ("eikonal.harness.native.shell"
               "eikonal.harness.test-support.shell-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.subprocess.subprocess"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "render")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.shell/tests '#:run-tests)))
