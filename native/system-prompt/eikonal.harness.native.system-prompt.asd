(defsystem "eikonal.harness.native.system-prompt"
  :description "The system-prompt registry as a native service"
  :long-description
  "P3 migration of core/system-prompt.  The registry, its interpolators, its
renderers, its placements, and its tool-order fold are copied; the
`cordis:defservice' tail becomes SYSTEM-PROMPT, a plain DEFINE-SERVICE class that
is not a `cordis:service'.  The registration context and the configuration are
constructor arguments, and the change-notification emitter is an optional host
capability that defaults to emitting through the registration context.  No body
resolves a service through `cordis:context-get': the registry resolves no other
service.

ACTIVATE registers the built-ins and keeps every disposer; DEACTIVATE runs them
in reverse, so unloading the providing fiber withdraws the identity and persona
sections (and the runtime-context suppressor when configured) together.

The system names the legacy package on purpose: it is the bridged anchor for the
transition.  +SYSTEM-PROMPT-SERVICE-NAME+, +PERSONA-PREFIX-SECTION+,
+PERSONA-SUFFIX-SECTION+, +TOOL-ORDER-REST+, and the whole refusal family are
imported and re-exported, so the key a consumer resolves and the condition a
legacy provider signals are the same objects under both spellings.  The
registration store is imported too, so both protocol spellings operate on one
layer aggregate.  The six protocol entry points dispatch a legacy provider onto
the legacy function, and the native class names the two slots the legacy
functions read with the legacy accessor symbols plus the two framework accessors,
so a legacy consumer reaches a native provider.  The bridge goes away with the
legacy package.

`@deepseek-ai/dsh-invariants' is recorded as not ported throughout this
repository, so the invariant companion and its spec have no counterpart; the one
check whose absence would silently drop a section is made where the text is used.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cl-ppcre"
               "schemastery"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.util.values"
               "eikonal.harness.core.scope"
               "eikonal.harness.core.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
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
               "schemastery"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "system-prompt")
                             (:file "scoped")
                             (:file "tool-order")
                             (:file "bridge"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.system-prompt/tests '#:run-tests)))
