(defsystem "eikonal.harness.native.system-prompt"
  :description "The system-prompt registry as a native service"
  :long-description
  "Port of @deepseek-ai/dsh-system-prompt.  The registry, its interpolators, its
renderers, its placements, and its tool-order fold are the module; the
`cordis:defservice' tail became SYSTEM-PROMPT, a plain DEFINE-SERVICE class that
is not a `cordis:service'.  The registration context and the configuration are
constructor arguments, and the change-notification emitter is an optional host
capability that defaults to emitting through the registration context.  No body
resolves a service through `cordis:context-get': the registry resolves no other
service.

ACTIVATE registers the built-ins and keeps every disposer; DEACTIVATE runs them
in reverse, so unloading the providing fiber withdraws the identity and persona
sections (and the runtime-context suppressor when configured) together.

The service key, the centrally allocated names, the refusal family, and the
registration store are defined here.  SYSTEM-PROMPT-SERVICE-NAME is the key a
consumer resolves the service by, the persona and tool-order constants are the
shared deployment vocabulary, and every refusal the registry signals is one of
this package's own classes.

`@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
repository, so the invariant companion and its spec have no counterpart; the one
check whose absence would silently drop a section is made where the text is used.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "eikonal.harness.native.config"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.util.values"
               "eikonal.harness.core.scope")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.system-prompt/tests"))))

(defsystem "eikonal.harness.native.system-prompt/tests"
  :description "FiveAM test suite for the native system-prompt seam"
  :depends-on ("eikonal.harness.native.system-prompt"
               "eikonal.harness.test-support.system-prompt-testkit"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "eikonal.harness.core.scope"
               "eikonal.harness.util.json"
               "cordis"
               "eikonal.harness.native.config"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "system-prompt")
                             (:file "scoped")
                             (:file "tool-order")
                             (:file "lifecycle"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.system-prompt/tests '#:run-tests)))
