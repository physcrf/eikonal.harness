(defsystem "eikonal.harness.native.tool-cordis"
  :description "Native port of the tool-cordis live-config inspection query"
  :long-description
  "P3 migration of extensions/tool-cordis.  The package is renamed to
eikonal.harness.native.tool-cordis and the legacy system is retired; the decision surface and
its checks are unchanged.  The ported sources had no plugin tail, so no
service class or context lookup is introduced.

Port of @deepseek-ai/dsh-tool-cordis's inspection query: the model-supplied fields, the
status a live entry reports, and the directory page.

Not ported: the cordis API catalog, the Config projection into JSON Schema, and the tool
registration.

Components load in the order PACKAGE, CONFIG."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "config"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-cordis/tests"))))

(defsystem "eikonal.harness.native.tool-cordis/tests"
  :description "FiveAM test suite for the tool-cordis inspection query"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.tool-cordis" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-cordis/tests '#:run-tests)))
