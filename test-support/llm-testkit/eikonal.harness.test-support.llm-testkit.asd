(defsystem "eikonal.harness.test-support.llm-testkit"
  :description "Mount helper for the native LLM seam"
  :long-description
  "A suite that used to mount EIKONAL.HARNESS.LLM.LLM:LLM-RUNTIME as a Cordis
plugin mounts a native EIKONAL.HARNESS.NATIVE.LLM:LLM-RUNTIME through the adapter
instead, provided under the same consumer-visible LLM key.  The helper is shared
by the seam's own suite and by consumer suites whose fixtures register adapters
against a context, so the wiring of the provide mapping lives in one place.

The legacy service is still a Cordis plugin and is mounted as before; only
instances that are native services go through this helper.  The native-to-legacy
method bridge in NATIVE.LLM is what keeps the adapter protocol calls working in
either direction."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
