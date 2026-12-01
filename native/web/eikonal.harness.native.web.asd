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

The legacy package stays loaded and is depended on, not copied around: the
consumer-visible +WEB-SERVICE-NAME+ is imported and re-exported so the tree's
`:provide' alist maps the native service onto the one symbol consumers already
use, and the legacy provider protocol generics and internal registry accessors
are specialized on the native classes at the end of INDEX.LISP, so a consumer
that still imports the legacy operations keeps working while the row is swapped.

The components load in the order PACKAGE, ERRORS, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.web.web")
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
