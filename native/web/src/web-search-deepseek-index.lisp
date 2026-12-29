;;;; index.lisp --- register the DeepSeek search provider with the web seam
;;;;
;;;; Port of `packages/web/web-search-deepseek/src/index.ts', itself ported once
;;;; already in `web/web-search-deepseek'.  It calls the Anthropic-compatible
;;;; Messages API with the native `web_search_20250305' tool.  The provider
;;;; reuses `DEEPSEEK_API_KEY' but not `DEEPSEEK_BASE_URL'; auxiliary search has
;;;; its own endpoint configuration.
;;;;
;;;; Differences from the source port:
;;;;
;;;;   The plugin tail is a native service
;;;;     upstream's `defplugin-class' with its `:inject' list and `CONFIG' validator
;;;;     becomes WEB-SEARCH-DEEPSEEK-SERVICE.  The registration context, the web
;;;;     seam instance, the HTTP transport capability, the optional credentials
;;;;     store and agent registry, and the row's configuration are constructor
;;;;     arguments, so no field resolves a service through a context lookup.
;;;;     ACTIVATE resolves the configuration, checks its limits, builds the
;;;;     provider, registers it with the seam, and keeps the registration's
;;;;     disposer; DEACTIVATE withdraws it in reverse.
;;;;   The settings section is not installed
;;;;     The source plugin mounts a `settings' injection context and registers
;;;;     its namespace with SETTINGS-INSTALL-SECTION.  That call is a context
;;;;     effect on the registering fiber — it answers no disposer an ACTIVATE
;;;;     could keep and run from DEACTIVATE — so a native service cannot own its
;;;;     lifetime.  The namespace, configuration shape, and RE-CONFIGURATION
;;;;     contract remain (the provider still reads its options through a thunk),
;;;;     and a composition that wants the section mounts a settings widget over
;;;;     this module's configuration defconfig; the fallback to the row
;;;;     configuration is what this port keeps.
;;;;   The optional planes are constructor arguments
;;;;     `ctx.get('credentials')' and `ctx.get('agents')' were optional-service
;;;;     reads through the reflection store.  Here the credentials store and the
;;;;     agent registry are ordinary constructor arguments, NIL when the
;;;;     composition has none; the launch environment still comes from the
;;;;     registration context, because it is a value a host may provide rather
;;;;     than a service.
;;;;   The provider's options are still projected per search
;;;;     `resolveApiKey', the endpoint, the model, and the two limits are read
;;;;     from the current configuration each time, so a composition that swaps
;;;;     the row's configuration object reaches the next search without
;;;;     re-registering the provider.
;;;;   The recorded request is a wire plist
;;;;     `DeepSeekSearchLlmRequest' becomes the plist `("endpoint" … "apiVersion"
;;;;     … "body" …)' the session log stores, since a session payload is the JSON
;;;;     value model rather than a class.

(in-package #:eikonal.harness.native.web-search-deepseek)

;;; ---------------------------------------------------------------------------
;;; The settings namespace
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +settings-namespace+ "web-search-deepseek"
  :test #'equalp
  :documentation "Settings namespace carrying this provider's endpoint, model, and key reference.

Retained as the module's configuration surface name even though this port does
not install the section; the defconfig below is the shape such a surface renders.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defconfig web-search-deepseek-config
  ((api-key
    :type :string
    :documentation "The literal API key, or NIL for a credential reference.")
   (api-key-env
    :type :string :default "DEEPSEEK_API_KEY"
    :documentation "The credential reference named when the configuration states none.")
   (base-url
    :type :string
    :documentation "The search endpoint root, or NIL for the environment/default.")
   (model
    :type :string :default "deepseek-v4-flash"
    :documentation "The model name the search request uses.")
   (api-version
    :type :string :default "2023-06-01"
    :documentation "The `anthropic-version' header value.")
   (max-tokens
    :type :number :default 4096
    :documentation "The upper bound on generated tokens for the Messages request.")
   (max-uses
    :type :number :default 5
    :documentation "The maximum `web_search' server-tool uses per request.")
   ;; The transport seam, which upstream takes from the platform.  Loose,
   ;; so a host that states one in the composition entry keeps it and the
   ;; provider calls it; without one the seam's own HTTP-REQUEST stands.
   (fetch
    :type t :default nil
    :documentation "The transport seam, or NIL for the platform's HTTP transport.")))

(defun resolve-configuration (configuration)
  "Answer the deployment plist the search provider reads from CONFIGURATION."
  (list :api-key (web-search-deepseek-config-api-key configuration)
        :api-key-env (web-search-deepseek-config-api-key-env configuration)
        :base-url (web-search-deepseek-config-base-url configuration)
        :model (web-search-deepseek-config-model configuration)
        :api-version (web-search-deepseek-config-api-version configuration)
        :max-tokens (web-search-deepseek-config-max-tokens configuration)
        :max-uses (web-search-deepseek-config-max-uses configuration)
        :fetch (web-search-deepseek-config-fetch configuration)))

(defun %assert-number-limit (name value)
  "Refuse VALUE unless it is a number >= 1 that is a multiple of one, naming NAME."
  (unless (numberp value)
    (error 'validation-error
           :message (format nil "expected number but got ~a" value)
           :path (list name)))
  (unless (>= value 1)
    (error 'validation-error
           :message (format nil "expected number >= 1 but got ~a" value)
           :path (list name)))
  (unless (integerp value)
    (error 'validation-error
           :message (format nil "expected number multiple of 1 but got ~a" value)
           :path (list name)))
  value)

(defun %assert-config (config)
  "Refuse CONFIG when its numeric limits are not positive whole numbers.

The defconfig has already refused wrong types; this restores the schema's `>= 1'
and `multiple of 1' wording for a value it admitted as a bare number, and answers
CONFIG unchanged."
  (%assert-number-limit :max-tokens (json-object-field config :max-tokens))
  (%assert-number-limit :max-uses (json-object-field config :max-uses))
  config)

;;; ---------------------------------------------------------------------------
;;; Projecting one search's options
;;; ---------------------------------------------------------------------------

(defun %resolve-credential (store ref environment)
  "The credential REF names, from whichever plane the composition supplied.

A configured credentials seam ranks against its managed store; without one the
launching environment is the whole credential plane."
  (if store
      (let ((hit (credential-resolve store ref)))
        (when hit (resolved-credential-value hit)))
      (let* ((entry (launch-environment-get environment ref))
             (value (and entry (launch-environment-entry-value entry))))
        (when (%nonempty-string value) value))))

(defun %record-request (registry request)
  "Record REQUEST on the initiating agent's session, when there is one.

The original reads `ctx.get('agents')?.currentInitiator()?.session.append(…)';
both optional steps are kept, the second also tolerating a disposed initiator
scope, which answers NIL rather than raising the way the required form does.
REGISTRY is the agent registry the composition supplied, or NIL."
  (when registry
    (let ((agent (handler-case (agent-registry-current-initiator registry)
                   (initiator-scope-disposed-error () nil))))
      (when agent
        (session-append (agent-session agent)
                        :web/deepseek-search-llm-request
                        request)))))

(defun resolve-options (context config &key credentials agents fetch)
  "Project CONFIG into the option plist the provider serves its next search with.

CONTEXT is the registration context, read for the launching environment only;
CREDENTIALS and AGENTS are the optional service instances the composition
supplied, and FETCH is the transport capability every request goes through.
Environment fallbacks stay here rather than in the provider: every value it reads
is already fully defaulted.  The literal key is omitted when empty, so a blank
never masks a resolvable credential."
  (let* ((api-key-env (credential-ref (or (json-object-field config :api-key-env)
                                          +default-api-key-env+)))
         (literal (%nonempty-string (json-object-field config :api-key)))
         (environment (launch-environment-of context)))
    (list :api-key literal
          :resolve-api-key (lambda ()
                             (%resolve-credential credentials api-key-env environment))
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
          :record-request (lambda (request) (%record-request agents request))
          :fetch (or fetch (json-object-field config :fetch)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +web-search-deepseek-inject+ (list +web-service-name+)
  :test #'equalp
  :documentation "The services this module requires, in the original's order.

The native service takes the web seam instance as a constructor argument; this
constant is the dependency spelling a composition row writes.")

(defun register-web-search-deepseek (context web configuration fetch
                                     &key credentials agents)
  "Validate CONFIGURATION, build the provider, and register it with WEB.

CONTEXT is the registration context the seam files the registration's disposer
on.  FETCH is the HTTP transport capability the composition supplies; when it is
NIL the configuration's own `:fetch' field stands, which is the source schema's
transport seam.  CREDENTIALS and AGENTS are the optional service instances the
options projection reads.  Answers (VALUES PROVIDER DISPOSERS); the configuration
is validated before the provider is built, so an unusable row registers nothing."
  (%assert-config configuration)
  (let ((provider (make-deepseek-search-provider
                   (lambda ()
                     (resolve-options context configuration
                                      :credentials credentials
                                      :agents agents
                                      :fetch fetch)))))
    (values provider
            (list (web-runtime-register-search-provider web context provider)))))

(define-service web-search-deepseek-service
    (:requires
     (list eikonal.harness.native.web:+web-service-name+
           eikonal.harness.native.agent:+agents-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The DeepSeek-backed web search provider, registered with the web seam.

CONTEXT is the registration context; WEB is the web seam instance the provider is
registered into; FETCH is the HTTP transport capability every request goes
through; CONFIGURATION is the row's own configuration plist.  CREDENTIALS and
AGENTS are the optional credentials store and agent registry the options
projection reads, NIL when the composition has none.  All of them are constructor
arguments, so the composition wires the dependencies instead of the service
resolving a service through a context.  ACTIVATE validates the configuration,
builds the provider, registers it, and keeps the registration's disposer;
DEACTIVATE withdraws it in reverse order.")
  ((context :initarg :context :reader web-search-deepseek-service-context)
   (web :initarg :web :reader web-search-deepseek-service-web)
   (fetch :initarg :fetch :initform nil :reader web-search-deepseek-service-fetch)
   (credentials :initarg :credentials :initform nil
                :reader web-search-deepseek-service-credentials)
   (agents :initarg :agents :initform nil
           :reader web-search-deepseek-service-agents)
   (configuration :initarg :configuration :initform nil
                  :reader web-search-deepseek-service-configuration)
   (provider :initform nil :accessor web-search-deepseek-service-provider)))

(defmethod activate ((service web-search-deepseek-service))
  "Build the provider over the row's configuration and register it with the seam.

The configuration is resolved and its numeric limits checked first, so a
deployment with an unusable field registers nothing at all.  The provider is
built once: its options thunk projects the configuration per search, so a later
settings commit reaches the next search without re-registering it."
  (multiple-value-bind (provider disposers)
      (register-web-search-deepseek
       (web-search-deepseek-service-context service)
       (web-search-deepseek-service-web service)
       (resolve-configuration
        (or (web-search-deepseek-service-configuration service)
            (make-web-search-deepseek-config '())))
       (web-search-deepseek-service-fetch service)
       :credentials (web-search-deepseek-service-credentials service)
       :agents (web-search-deepseek-service-agents service))
    (setf (web-search-deepseek-service-provider service) provider)
    (service-add-disposers service disposers))
  service)
