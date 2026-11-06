;;;; index.lisp --- register the Perplexity search provider with the web seam
;;;;
;;;; Port of `packages/web/web-search-perplexity/src/index.ts'.
;;;;
;;;; All configuration members are optional: `apply' fills the environment and
;;;; constant defaults, and an empty key makes the provider unavailable rather than
;;;; failing the mount.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function and `apply' is REGISTER-PERPLEXITY-PROVIDER
;;;;     CL:APPLY is package-locked, as in the port's other web providers.
;;;;   The launch environment is the port's own reader
;;;;     `launchEnvironmentOf(ctx).get("PERPLEXITY_API_KEY")?.value' is
;;;;     LAUNCH-ENVIRONMENT-GET plus the entry's VALUE.

(in-package #:eikonal.harness.web.web-search-perplexity)

(defparameter +config-schema+
  (schemastery:schema-object
   (list :api-key (schemastery:schema-string)
         :base-url (schemastery:schema-string)
         :model (schemastery:schema-string)
         :max-tokens (schemastery:schema-min (schemastery:schema-natural) 1)
         :search-recency (schemastery:schema-union
                          (list (schemastery:schema-const "day")
                                (schemastery:schema-const "week")
                                (schemastery:schema-const "month")
                                (schemastery:schema-const "year")))
         ;; The transport seam.  A row names the function it wants, as the
         ;; llm-deepseek row does; the default is the port's HTTP client.
         :fetch (schemastery:schema-any)))
  "The plugin's configuration shape: every member is optional.")

(defun validate-config (config)
  "Validate CONFIG for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %environment-api-key (ctx)
  "The launch environment's PERPLEXITY_API_KEY, or the empty string."
  (let* ((environment (launch-environment-of ctx))
         (entry (launch-environment-get environment "PERPLEXITY_API_KEY")))
    (or (and entry (launch-environment-entry-value entry)) "")))

(defun register-perplexity-provider (ctx config)
  "Register the Perplexity search provider with CTX's web runtime.

Every environment layer may name the key: the product trusts the project it is
launched in, and the managed store is not involved here."
  (let ((options (make-perplexity-options
                  :api-key (or (getf config :api-key) (%environment-api-key ctx))
                  :base-url (getf config :base-url)
                  :model (getf config :model)
                  :max-tokens (getf config :max-tokens)
                  :search-recency (getf config :search-recency)
                  :fetch (or (getf config :fetch) #'http-request))))
    (web-runtime-register-search-provider
     (cordis:context-get ctx +web-service-name+)
     ctx
     (make-perplexity-search-provider :options options))
    nil))

(cordis:defplugin-class web-search-perplexity () ()
  :inject (list +web-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin web-search-perplexity) scope)
  "Load the Perplexity search provider row: register one search backend with `web'."
  (declare (ignore scope))
  (register-perplexity-provider (cordis:lifecycle-plugin-ctx plugin)
                                (cordis:lifecycle-plugin-config plugin)))
