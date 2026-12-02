(defsystem "eikonal.harness.native.web"
  :description "The web capability seam as a native service"
  :long-description
  "P3 migration of web/web.  The two provider registries, the provider-selecting
execution rules, the source cap, the request/result vocabulary, and the provider
protocol are unchanged; the plugin tail becomes WEB-RUNTIME, a plain
DEFINE-SERVICE class that is not a `cordis:service'.  The registration context,
the row's configuration, and the launch environment are constructor arguments,
so no body resolves a service through `cordis:context-get'.  ACTIVATE validates
the configuration, resolves the two provider pins, and stores the (empty) list of
disposers this service owns; DEACTIVATE runs them in reverse.  A provider
registration still belongs to the caller's context through CONTEXT-EFFECT, which
is what makes disposing the contributing fiber unregister it.

The package owns the whole seam: the service name, the operational overrides,
the request/result vocabulary, the provider protocol, the service, and the
error.  Every consumer imports +WEB-SERVICE-NAME+ and the protocol from here, so
the tree's `:provide' alist and a consumer's read meet the same symbol.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.native.config"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.launch-environment")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.web/tests"))))

(defsystem "eikonal.harness.native.web/tests"
  :description "FiveAM test suite for the native web capability seam"
  :depends-on ("eikonal.harness.native.web"
               "eikonal.harness.native.compat"
               "eikonal.harness.util.test-support"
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
             (symbol-call '#:eikonal.harness.native.web/tests '#:run-tests)))
