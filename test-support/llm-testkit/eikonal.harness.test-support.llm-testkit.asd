(defsystem "eikonal.harness.test-support.llm-testkit"
  :description "Mount helper for the native LLM seam"
  :long-description
  "Mount helper for the native LLM seam: mounts LLM-RUNTIME through the host and provides it under the consumer-visible LLM key.  Shared by the seam's own suite and by consumer suites whose fixtures register adapters against a context, so the provide mapping lives in one place."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.service"

               "eikonal.harness.native.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
