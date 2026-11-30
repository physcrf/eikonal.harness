;;;; index.lisp --- register the DeepSeek search provider with the web seam
;;;;
;;;; Port of `packages/web/web-search-deepseek/src/index.ts'.  It calls the
;;;; Anthropic-compatible Messages API with the native `web_search_20250305'
;;;; tool.  The provider reuses `DEEPSEEK_API_KEY' but not `DEEPSEEK_BASE_URL';
;;;; auxiliary search has its own endpoint configuration.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `export const name', `export const inject', `export const Config', and
;;;;     `apply(ctx, config)' are one Cordis plugin here.  CORDIS:DEFPLUGIN
;;;;     registers the metadata on the function's name symbol, so the name a
;;;;     configuration row writes is that symbol's hyphenated form and the inject
;;;;     list is read at load time.
;;;;   There is no asynchrony
;;;;     `resolveApiKey' answers a promise upstream.  Every service it consults —
;;;;     the credentials store, the launch environment, the agents registry —
;;;;     answers synchronously here, so it is a plain function.
;;;;   The operational planes are read through the port's seams
;;;;     `ctx.get('credentials')' and `ctx.get('agents')' are optional-service
;;;;     reads through the reflection store, which is the counterpart of the
;;;;     original's `?.' — a `context-get' would walk the reading fiber instead
;;;;     and raise for a service the composition never loaded.  The launch
;;;;     environment is DSL.UTIL.LAUNCH-ENVIRONMENT rather than `process.env',
;;;;     which falls back to the inherited process environment.
;;;;   The section is installed from the settings injection context
;;;;     `settingsCtx.settings.installSection(ctx, …)' registers the section on
;;;;     the injection fiber while the unloading check follows the consumer.  The
;;;;     port's SETTINGS-INSTALL-SECTION splits those two roles explicitly, so
;;;;     the registering context is the injected one and `:owner' is this plugin.
;;;;   The recorded request is a wire plist
;;;;     `DeepSeekSearchLlmRequest' becomes the plist `("endpoint" … "apiVersion"
;;;;     … "body" …)' the session log stores, since a session payload is the JSON
;;;;     value model rather than a class.

(in-package #:eikonal.harness.web.web-search-deepseek)

;;; ---------------------------------------------------------------------------
;;; The settings namespace
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +settings-namespace+ "web-search-deepseek"
  :test #'equalp
  :documentation "Settings namespace carrying this provider's endpoint, model, and key reference.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :api-key (schemastery:schema-role (schemastery:schema-string) :secret)
         :api-key-env
         (schemastery:schema-default
          (schemastery:schema-role (schemastery:schema-string) :credential-ref)
          +default-api-key-env+)
         ;; Declared here rather than only at the use site: a configuration
         ;; surface renders the resolved section, so a default the schema does
         ;; not carry reads there as no value at all.
         :base-url (schemastery:schema-string)
         :model
         (schemastery:schema-default (schemastery:schema-string)
                                     +deepseek-default-model+)
         :api-version
         (schemastery:schema-default (schemastery:schema-string)
                                     +deepseek-default-api-version+)
         :max-tokens
         (schemastery:schema-default
          (schemastery:schema-min
           (schemastery:schema-step (schemastery:schema-number) 1)
           1)
          +deepseek-default-max-tokens+)
         :max-uses
         (schemastery:schema-default
          (schemastery:schema-min
           (schemastery:schema-step (schemastery:schema-number) 1)
           1)
          +deepseek-default-max-uses+)
         ;; The transport seam, which upstream takes from the platform.  Loose,
         ;; so a host that states one in the composition entry keeps it and the
         ;; provider calls it; without one the seam's own HTTP-REQUEST stands.
         :fetch (schemastery:schema-any)))
  "The plugin's configuration shape: every field optional.

`apiKey' is a literal secret a configuration surface redacts; `apiKeyEnv' names
the credential reference.  Endpoint, model, and the two limits all carry the
constants as defaults.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; Service seams
;;; ---------------------------------------------------------------------------

(defun %optional-service (ctx name)
  "The service NAME as CTX reads it with `ctx.get', or NIL when nothing provides it.

The reflection store, which every context in one isolation scope shares, is what
the original's `ctx.get' reads; CONTEXT-GET would walk the reading fiber's chain
instead and so sees only what is provided at or above the reading context."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx name))

;;; ---------------------------------------------------------------------------
;;; Projecting one search's options
;;; ---------------------------------------------------------------------------

(defun %resolve-credential (ctx ref environment)
  "The credential REF names, from whichever plane CTX has.

A configured credentials seam ranks against its managed store; without one the
launching environment is the whole credential plane."
  (let ((store (%optional-service ctx 'credentials)))
    (if store
        (let ((hit (credential-resolve store ref)))
          (when hit (resolved-credential-value hit)))
        (let* ((entry (launch-environment-get environment ref))
               (value (and entry (launch-environment-entry-value entry))))
          (when (%nonempty-string value) value)))))

(defun %record-request (ctx request)
  "Record REQUEST on the initiating agent's session, when there is one.

The original reads `ctx.get('agents')?.currentInitiator()?.session.append(…)';
both optional steps are kept, the second also tolerating a disposed initiator
scope, which answers NIL rather than raising the way the required form does."
  (let ((registry (%optional-service ctx +agents-service-name+)))
    (when registry
      (let ((agent (handler-case (agent-registry-current-initiator registry)
                     (initiator-scope-disposed-error () nil))))
        (when agent
          (session-append (agent-session agent)
                          :web/deepseek-search-llm-request
                          request))))))

(defun resolve-options (ctx config)
  "Project CONFIG into the option plist the provider serves its next search with.

Environment fallbacks stay here rather than in the provider: every value it
reads is already fully defaulted.  The literal key is omitted when empty, so a
blank never masks a resolvable credential."
  (let* ((api-key-env (credential-ref (or (json-object-field config :api-key-env)
                                          +default-api-key-env+)))
         (literal (%nonempty-string (json-object-field config :api-key)))
         (environment (launch-environment-of ctx)))
    (list :api-key literal
          :resolve-api-key (lambda ()
                             (%resolve-credential ctx api-key-env environment))
          :api-key-env api-key-env
          :base-url (or (json-object-field config :base-url)
                        (let ((entry (launch-environment-get environment
                                                              +search-base-url-env+)))
                          (and entry (launch-environment-entry-value entry)))
                        +deepseek-default-base-url+)
          :model (or (json-object-field config :model) +deepseek-default-model+)
          :api-version (or (json-object-field config :api-version) +deepseek-default-api-version+)
          :max-tokens (or (json-object-field config :max-tokens) +deepseek-default-max-tokens+)
          :max-uses (or (json-object-field config :max-uses) +deepseek-default-max-uses+)
          :record-request (lambda (request) (%record-request ctx request))
          :fetch (json-object-field config :fetch))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class web-search-deepseek () ()
  :inject (list +web-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin web-search-deepseek) scope)
  "Register the DeepSeek search provider with `ctx.web'.

The provider is handed a thunk, so a settings section committed later reaches
the next search without re-registering it — re-registering would make the seam's
selection observable to the user as a flicker."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (config (cordis:lifecycle-plugin-config plugin))
         (current (lambda () config)))
    (cordis:context-inject
     ctx (list 'settings)
     (lambda (settings-ctx settings-config)
       (declare (ignore settings-config))
       (settings-install-section
        (cordis:context-get settings-ctx 'settings)
        settings-ctx +settings-namespace+ +config-schema+ config
        (list :set-source (lambda (source) (setf current source))
              ;; The registration carries no resolved value: the provider
              ;; projects the section per search, so a committed change needs no
              ;; re-registration.
              :on-change (lambda () nil))
        :owner ctx)))
    (web-runtime-register-search-provider
     (cordis:context-get ctx +web-service-name+)
     ctx
     (make-deepseek-search-provider
      (lambda () (resolve-options ctx (funcall current))))))
  nil)
