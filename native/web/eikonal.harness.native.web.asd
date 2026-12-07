(defsystem "eikonal.harness.native.web"
  :description "The web family, folded into one system"
  :version "0.1.0"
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
