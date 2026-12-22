(defsystem "eikonal.harness.native.web"
  :description "The web family, folded into one system"
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.host" "eikonal.harness.native.config" "eikonal.harness.native.service" "eikonal.harness.native.llm" "eikonal.harness.util.launch-environment" "eikonal.harness.util.http" "eikonal.harness.util.timeout" "babel" "sb-bsd-sockets" "eikonal.harness.util.json" "eikonal.harness.native.credentials" "eikonal.harness.native.agent" "eikonal.harness.native.session")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "web-package")
                             (:file "web-errors")
                             (:file "web-index")
                             (:file "web-fetch-http-package")
                             (:file "web-fetch-http-errors")
                             (:file "web-fetch-http-policy")
                             (:file "web-fetch-http-provider")
                             (:file "web-fetch-http-index")
                             (:file "web-search-deepseek-package")
                             (:file "web-search-deepseek-provider")
                             (:file "web-search-deepseek-index")))))

;;;; RH2.6: the tests .asd for this directory folded into the source system.
(defsystem "eikonal.harness.native.web/tests"
  :description "FiveAM suite for the native web search/fetch seam"
  :depends-on ("eikonal.harness.native.web"
               "eikonal.harness.native.host"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.session"
               "eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cosmokit"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.web/tests '#:run-tests)))

;;;; RH2.6: web-fetch-http tests; the package lives in native/web/src, so this suite is a
;;;; secondary system of eikonal.harness.native.web.
(defsystem "eikonal.harness.native.web/web-fetch-http/tests"
  :description "FiveAM suite for the native public HTTP(S) fetch provider"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"

               "eikonal.harness.native.web"
               "eikonal.harness.util.timeout"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "web-fetch-http"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.web-fetch-http/tests '#:run-tests)))

;;;; RH2.6: web-search-deepseek tests; the package lives in native/web/src, so this suite is a
;;;; secondary system of eikonal.harness.native.web.
(defsystem "eikonal.harness.native.web/web-search-deepseek/tests"
  :description "FiveAM suite for the native DeepSeek web search provider"
  :depends-on ("eikonal.harness.test-support"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.web"

               "eikonal.harness.native.web"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.launch-environment"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "web-search-deepseek"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.web-search-deepseek/tests '#:run-tests)))
