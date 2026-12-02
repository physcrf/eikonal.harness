(defsystem "eikonal.harness.native.compaction-image-offload"
  :description "The image-offload recovery service as a native service"
  :long-description
  "P3 migration of compaction/compaction-image-offload.  The `image/offload'
projection, the depth-first occurrence selectors, the immutable message
application, and the two recovery decisions are unchanged; the plugin tail becomes
a plain native service whose dependencies arrive as constructor arguments, whose
activate keeps every disposer, and whose deactivate runs them in reverse.

The native class deliberately does not subclass a Cordis plugin: it is a plain
DEFINE-SERVICE class.  It takes the session store, the agent registry, the
registration context, and the host's listener capability as constructor arguments,
so no body resolves a service through `cordis:context-get'.  The compatibility
question for consumers is different from the service-shaped ports: nobody calls a
protocol function on the plugin object or specializes on its class, but two
packages import pure values from the legacy package and would need their import
switched to this one when the row swaps — SESSION/SESSION-FORMAT-CATALOG imports
`+image-offload-projection+' for its composed catalog, and
COMPACTION/COMPACTION-TOOL-RESULT-PRUNER's tests import the same projection and
`make-image-offload-target' for their fixtures.  The legacy package stays loaded
until those imports move; both projection values are the same pure definition.

The legacy system's end-to-end spec cases drive a full agent-loop harness with
`@deepseek-ai/dsh-compaction-basic' and `@deepseek-ai/dsh-token-meter', so they are
not ported here; the two decisions are exercised directly instead, and the
ported-compaction end-to-end cases follow the backends that make them runnable.
The test fixture mounts the service through
EIKONAL.HARNESS.NATIVE.COMPAT:NATIVE-CONTEXT-PLUGIN with `:provide nil' and resolves
the store and registry instances with HOST-SERVICE.

The components load in the order PACKAGE, ERRORS, PROJECT-MESSAGE, PROJECTION,
IMAGE-OFFLOAD, INDEX, which is upstream's order: PROJECTION owns the value
`projection.ts' exports and INDEX is the plugin `index.ts' is."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.values"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "project-message")
                             (:file "projection")
                             (:file "image-offload")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.compaction-image-offload/tests"))))

(defsystem "eikonal.harness.native.compaction-image-offload/tests"
  :description "FiveAM test suite for the native image-offload service"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.native.compaction-image-offload"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
               "cordis"
               "eikonal.harness.core.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "projection")
                             (:file "image-offload")
                             (:file "plugin"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.compaction-image-offload/tests
                          '#:run-tests)))
