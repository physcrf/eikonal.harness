(defsystem "eikonal.harness.native.shell"
  :description "The bash execution capability seam as a native service"
  :long-description
  "P3 migration of shell/shell.  The request, spec, result, process, and captured
output vocabulary, the exit-status marker parser, the refusal family, and the
three execution generic functions are unchanged; the Cordis service tail becomes
SHELL-EXECUTOR, a plain DEFINE-SERVICE class that is not a `cordis:service'.  The
seam has no service dependencies of its own, so the constructor takes only the
native service's own name and the class keeps the disposer list its ACTIVATE
resets and its DEACTIVATE runs in reverse.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +SHELL-SERVICE-NAME+, +SHELL-SETTINGS-NAMESPACE+, SHELL-ERROR, and
UNIMPLEMENTED-OPERATION-ERROR are imported and re-exported, so the key a consumer
resolves and the condition a legacy provider signals are the same objects under
both spellings.  The protocol generics and the process accessors are specialized
in both directions at the end of INDEX.LISP: a legacy provider (BASH-LOCAL,
BASH-SANDBOX) dispatches a native consumer through the legacy generic, and a
native provider dispatches a legacy consumer through the native generic.  The
bridge goes away with the legacy package.

The components load in the order PACKAGE, ERRORS, VOCABULARY, RENDER, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.shell.shell")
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
