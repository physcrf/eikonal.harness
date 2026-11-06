;;;; index.lisp --- register the Exa search provider with the web seam
;;;;
;;;; Port of `packages/web/web-search-exa/src/index.ts'.
;;;;
;;;; The plugin contributes a search provider to the `web' registry without owning
;;;; the service.  Every configuration member is optional: `apply' fills the
;;;; environment and constant defaults, and an empty key makes the provider
;;;; unavailable rather than failing the mount.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `name', `inject', `Config', and `apply' are one CORDIS:DEFPLUGIN here, as
;;;;     in the port's other web providers.
;;;;   `apply' is REGISTER-EXA-PROVIDER
;;;;     CL:APPLY is package-locked.
;;;;   The launch environment is the port's own reader
;;;;     `launchEnvironmentOf(ctx).get("EXA_API_KEY")?.value' is
;;;;     LAUNCH-ENVIRONMENT-GET + the entry's VALUE, which is the same every-layer
;;;;     read the deepseek provider performs.

(in-package #:eikonal.harness.web.web-search-exa)

(defparameter +config-schema+
  (schemastery:schema-object
   (list :api-key (schemastery:schema-string)
         :base-url (schemastery:schema-string)
         :search-type (schemastery:schema-union
                       (list (schemastery:schema-const "auto")
                             (schemastery:schema-const "keyword")
                             (schemastery:schema-const "neural")))
         :num-results (schemastery:schema-min (schemastery:schema-natural) 1)
         :highlights-per-result (schemastery:schema-min (schemastery:schema-natural) 1)
         ;; The transport seam.  A row names the function it wants, as the
         ;; llm-deepseek row does; the default is the port's HTTP client.
         :fetch (schemastery:schema-any)))
  "The plugin's configuration shape: every member is optional.

An empty key makes the provider unavailable rather than refusing the mount, which
is what `available()' reports to the seam.")

(defun validate-config (config)
  "Validate CONFIG for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %environment-api-key (ctx)
  "The launch environment's EXA_API_KEY, or the empty string."
  (let* ((environment (launch-environment-of ctx))
         (entry (launch-environment-get environment "EXA_API_KEY")))
    (or (and entry (launch-environment-entry-value entry)) "")))

(defun register-exa-provider (ctx config)
  "Register the Exa search provider with CTX's web runtime.

Every environment layer may name the key: the product trusts the project it is
launched in, and the managed store is not involved here."
  (let ((options (make-exa-options
                  :api-key (or (getf config :api-key) (%environment-api-key ctx))
                  :base-url (getf config :base-url)
                  :search-type (getf config :search-type)
                  :num-results (getf config :num-results)
                  :highlights-per-result (getf config :highlights-per-result)
                  :fetch (or (getf config :fetch) #'http-request))))
    (web-runtime-register-search-provider
     (cordis:context-get ctx +web-service-name+)
     ctx
     (make-exa-search-provider :options options))
    nil))

(cordis:defplugin-class web-search-exa () ()
  :inject (list +web-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin web-search-exa) scope)
  "Load the Exa search provider row: register one search backend with `web'."
  (declare (ignore scope))
  (register-exa-provider (cordis:lifecycle-plugin-ctx plugin)
                         (cordis:lifecycle-plugin-config plugin)))
