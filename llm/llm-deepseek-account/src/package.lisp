;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.llm.llm-deepseek-account
  (:use #:cl)
  (:import-from #:eikonal.harness.llm.llm-deepseek
                #:resolve-adapter-options)
  (:export
   #:account-refresh
   #:account-refresh-catalog
   #:make-account-refresh
   #:refresh-tick
   #:refresh-loop-start
   #:refresh-loop-stop
   #:install-account-refresh
   #:real-time-ms
   #:+plugin-name+
   #:+provider+
   #:+default-models-timeout-ms+
   #:+default-models-max-age-ms+
   #:+max-timer-delay-ms+
   #:plain-account-options
   #:listing-endpoint
   #:resolve-override
   #:resolve-account-options
   #:version-at-least-p
   #:layered #:listed #:gate-of
   #:resolve-account-catalog
   #:+listed-modalities+ #:+listing-timeout-code+
   #:requirement-of #:capabilities-of #:badge-of #:parse-model-listing
   #:+client-product-key+ #:+max-badge-text-length+
   #:+provider-route+ #:+token-header+
   #:+account-quota-exceeded-code+ #:+account-token-invalid-code+
   #:refuse-model #:sign-in-required-error #:authentication #:map-request-error
   #:account-model-catalog #:make-account-model-catalog
   #:account-model-catalog-changed
   #:account-model-catalog-listing
   #:catalog-current #:catalog-view #:catalog-begin-load
   #:catalog-record-load #:catalog-record-failure #:catalog-dispose
   #:catalog-rescope))
