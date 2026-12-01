(defsystem "eikonal.harness.web.web"
  :description "Common Lisp port of the harness web capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-web from TypeScript to Common Lisp.

The Service Definition role of the web capability seam (`ctx.web'): registries and
provider-selecting execution for search and fetch.  Duplicate ids are rejected.
At execution time a configured provider must exist and be usable; without one,
exactly one usable provider is required, so selection never depends on
registration order.  `src/index.ts' and `src/types.ts' are the original's whole
runtime content.

See src/index.lisp for the deviations, chief among them structure-typed requests
and results, a shared provider base class, and an environment read through the
launch-environment seam rather than `process.env'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.launch-environment")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.web.web/tests"))))

(defsystem "eikonal.harness.web.web/tests"
  :description "FiveAM test suite for the web capability seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.web.web"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.web.web/tests '#:run-tests)))
