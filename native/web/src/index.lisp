;;;; index.lisp --- the web access capability seam
;;;;
;;;; Port of `packages/web/web/src/index.ts' and `.../types.ts', and of the
;;;; Cordis service shape into a native one.  The Service Definition role of the
;;;; web seam: registries and provider-selecting execution for search and fetch.
;;;; Duplicate ids are rejected.  At execution time a configured provider must
;;;; exist and be usable; without one, exactly one usable provider is required, so
;;;; selection never depends on registration order.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Requests, results, and sources are structures
;;;;     The original's interfaces are object literals; here WEB-SEARCH-REQUEST,
;;;;     WEB-SEARCH-SOURCE, WEB-SEARCH-RESULT, WEB-FETCH-REQUEST,
;;;;     WEB-FETCH-RESULT and WEB-FETCH-BODY are structures with read-only
;;;;     accessors.  The closed fetch-body union becomes a kind-tagged structure
;;;;     with MAKE-WEB-FETCH-HTML and MAKE-WEB-FETCH-TEXT standing in for its two
;;;;     literals, so a provider cannot hand over a body whose kind the tool
;;;;     layer would have to guess at.
;;;;   Search and fetch providers share a base class for their id
;;;;     The original's two interfaces each declare `id' separately.  A common
;;;;     WEB-PROVIDER parent holds the one slot both registries key on, and the
;;;;     two capabilities are the subclasses WEB-SEARCH-PROVIDER and
;;;;     WEB-FETCH-PROVIDER.  The registries stay separate, which is the
;;;;     independence the original's own test asserts.
;;;;   Execution is synchronous, and the signal is forwarded unobserved
;;;;     The original's `search' and `fetch' answer promises and race nothing;
;;;;     they pass the AbortSignal to the provider and return what it answers.
;;;;     This port's provider protocol is synchronous, so the same call passes
;;;;     the signal through and returns the result directly.  Nothing here
;;;;     inspects the signal, so the forwarding contract is unchanged.
;;;;   The registration entries take the caller's context
;;;;     `registerProvider' files its effect into `this.ctx' upstream, which
;;;;     Cordis' traceable proxy rebinds to the caller, so a provider lives on the
;;;;     contributing fiber's lifetime.  There is no proxy here, so CTX is an
;;;;     explicit argument — the convention EIKONAL.HARNESS.JOBS.JOBS follows.  It decides the
;;;;     fiber that owns the registration, which is what makes the disposal of
;;;;     the contributing fiber unregister its provider (the HMR-safety property).
;;;;   The operational overrides come from the launch environment
;;;;     `$DSH_WEB_SEARCH_PROVIDER' and `$DSH_WEB_FETCH_PROVIDER' are read
;;;;     through EIKONAL.HARNESS.UTIL.LAUNCH-ENVIRONMENT, which falls back to the inherited
;;;;     process environment, rather than through `process.env' directly.  The
;;;;     precedence is the original's `??' — a configuration value wins even
;;;;     when it is the empty string, and the environment only fills an absent
;;;;     one.
;;;;   The ambiguity diagnostic names the ids in code-point order
;;;;     The original joins the usable providers' ids in Map insertion order,
;;;;     which an EQUAL hash table does not preserve.  The set of ids is the
;;;;     same; the sentence's order is made deterministic by sorting.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with `:config' and `:provide' becomes WEB-RUNTIME, a
;;;;     plain DEFINE-SERVICE class that does NOT inherit `cordis:service': the
;;;;     adapter provides the instance under the consumer-visible key, and a
;;;;     framework service would be activated a second time by that provide.
;;;;     CONTEXT (the registration context), CONFIGURATION (the row's own plist),
;;;;     and ENVIRONMENT (the launch environment capability) are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE validates the configuration and resolves the two provider pins;
;;;;     the registries exist from construction, so a provider that activates
;;;;     before this service still lands in the same table.  The service owns no
;;;;     registration of its own — every provider registration is an effect on
;;;;     the caller's context — so its disposer list is empty, and DEACTIVATE
;;;;     runs it reversed all the same, the contract every native service keeps
;;;;     for the effects it does own.
;;;;   The legacy protocol keeps working on this class
;;;;     The legacy package's provider generics and the four internal registry
;;;;     accessors are specialized on this class and its providers at the end of
;;;;     this file, and the framework's SERVICE-CTX answers the constructor's
;;;;     context.  A consumer that still imports the legacy operations can call
;;;;     them with the object the tree provides under +WEB-SERVICE-NAME+ and see
;;;;     no difference; native consumers call the same names from this package.
;;;;     The bridge goes away with the legacy package.

(in-package #:eikonal.harness.native.web)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +WEB-SERVICE-NAME+ is imported from the legacy package: the row's `:provide'
;;; alist maps this service onto that exact symbol, so both sides must name one
;;; symbol.

(alexandria:define-constant +search-provider-env+ "DSH_WEB_SEARCH_PROVIDER"
  :test #'equalp
  :documentation "Environment override for the configured search provider id.")

(alexandria:define-constant +fetch-provider-env+ "DSH_WEB_FETCH_PROVIDER"
  :test #'equalp
  :documentation "Environment override for the configured fetch provider id.")

;;; ---------------------------------------------------------------------------
;;; Request, result, and source vocabulary
;;; ---------------------------------------------------------------------------

(defstruct (web-search-request
            (:constructor make-web-search-request (&key query max-results)))
  "One search-capable backend is asked to search one query.

MAX-RESULTS is a tool-layer bound passed through unchanged and enforced on the
way back by the seam."
  (query "" :read-only t)
  (max-results nil :read-only t))

(defstruct (web-search-source
            (:constructor make-web-search-source
                (&key url title snippet published-at)))
  "One citeable source.  Only URL is required; the rest are optional because not
every provider returns them."
  (url "" :read-only t)
  (title nil :read-only t)
  (snippet nil :read-only t)
  (published-at nil :read-only t))

(defstruct (web-search-result
            (:constructor make-web-search-result
                (&key content (sources (vector)) truncated)))
  "Normalized search outcome: optional provider answer text, citeable sources,
and whether the seam cut the sources down to the request's bound."
  (content nil :read-only t)
  (sources (vector) :read-only t)
  (truncated nil :read-only t))

(defstruct (web-fetch-request
            (:constructor make-web-fetch-request (&key url)))
  "One fetch-capable backend is asked to retrieve one URL."
  (url "" :read-only t))

(defstruct (web-fetch-body
            (:constructor %make-web-fetch-body (kind content)))
  "The decoded body of a fetched resource, tagged by KIND (:HTML or :TEXT).

A closed union in the original; a structure tagged by KIND here, with the two
constructors below standing in for its two literals."
  (kind nil :read-only t)
  (content "" :read-only t))

(defun make-web-fetch-html (content)
  "A decoded HTML body carrying CONTENT."
  (%make-web-fetch-body :html content))

(defun make-web-fetch-text (content)
  "A decoded text body carrying CONTENT."
  (%make-web-fetch-body :text content))

(defstruct (web-fetch-result
            (:constructor make-web-fetch-result
                (&key url status-code body truncated)))
  "Normalized fetch outcome.

A successful network fetch of a non-2xx response is a result, not an error: the
status code is part of the fetched resource state.  A WEB-ERROR is reserved for
failures to safely retrieve or represent the resource."
  (url "" :read-only t)
  (status-code 0 :read-only t)
  (body nil :read-only t)
  (truncated nil :read-only t))

;;; ---------------------------------------------------------------------------
;;; The provider protocol
;;; ---------------------------------------------------------------------------

(defclass web-provider ()
  ((id :initarg :id :reader web-provider-id))
  (:documentation
   "Base for anything registerable with the web seam.

Holds the one slot both registries key on.  The two capability kinds are its
subclasses, so one reader serves both."))

(defclass web-search-provider (web-provider)
  ()
  (:documentation
   "A search-capable backend, registered with WEB-RUNTIME-REGISTER-SEARCH-PROVIDER."))

(defclass web-fetch-provider (web-provider)
  ()
  (:documentation
   "A fetch-capable backend, registered with WEB-RUNTIME-REGISTER-FETCH-PROVIDER."))

(defgeneric web-search-provider-available-p (provider)
  (:documentation
   "Whether PROVIDER is usable right now.  A cheap local check; no network call.")
  (:method ((provider web-search-provider))
    (declare (ignore provider))
    (error 'web-error
           :message "the web search provider does not implement available()"
           :code "WEB_PROVIDER_ERROR")))

(defgeneric web-search-provider-search (provider request &optional signal)
  (:documentation
   "Run REQUEST through PROVIDER, forwarding SIGNAL for cancellation.")
  (:method ((provider web-search-provider) request &optional signal)
    (declare (ignore provider request signal))
    (error 'web-error
           :message "the web search provider does not implement search()"
           :code "WEB_PROVIDER_ERROR")))

(defgeneric web-fetch-provider-ready-p (provider &optional llm-provider)
  (:documentation
   "Whether PROVIDER can authenticate an operation made for the LLM-PROVIDER route.

A cheap local check that makes no network call, and the second gate a model-facing
tool is admitted by: a provider that is registered and selected but cannot
authenticate would otherwise be offered by every step whose call then fails.  A
provider without an opinion counts as ready, which is what the shipped HTTP fetcher
relies on.")
  (:method ((provider web-fetch-provider) &optional llm-provider)
    (declare (ignore provider llm-provider))
    t))

(defgeneric web-search-provider-ready-p (provider &optional llm-provider)
  (:documentation
   "Whether PROVIDER can authenticate a search made for the LLM-PROVIDER route.

The search counterpart of WEB-FETCH-PROVIDER-READY-P, including the default: a
provider without an opinion counts as ready.")
  (:method ((provider web-search-provider) &optional llm-provider)
    (declare (ignore provider llm-provider))
    t))

(defgeneric web-fetch-provider-available-p (provider)
  (:documentation
   "Whether PROVIDER is usable right now.  A cheap local check; no network call.")
  (:method ((provider web-fetch-provider))
    (declare (ignore provider))
    (error 'web-error
           :message "the web fetch provider does not implement available()"
           :code "WEB_PROVIDER_ERROR")))

(defgeneric web-fetch-provider-fetch (provider request &optional signal)
  (:documentation
   "Retrieve REQUEST through PROVIDER, forwarding SIGNAL for cancellation.")
  (:method ((provider web-fetch-provider) request &optional signal)
    (declare (ignore provider request signal))
    (error 'web-error
           :message "the web fetch provider does not implement fetch()"
           :code "WEB_PROVIDER_ERROR")))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :search-provider (schemastery:schema-string)
         :fetch-provider (schemastery:schema-string)))
  "The plugin's configuration shape: the two provider pins, both optional.

The same fields the environment overrides feed, so there is no hidden priority
chain.  Values outside the shape are refused by the schema.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIGURATION slot.

Answers `(VALUES RESOLVED NIL)', or `(VALUES NIL ISSUES)' when the schema refuses
an entry.  The plugin's `:config' slot ran this before activation; ACTIVATE calls
it at the same point, so an unusable composition row registers nothing."
  (schemastery:schema-validate +config-schema+ config))

(defun %resolve-config (config)
  "Validate CONFIG, re-signalling every issue as the framework's config refusal."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service web-runtime
    (:documentation
     "The web access service, provided to the surrounding tree as `web'.

Selection semantics, resolved at execution time and never order-dependent:
a configured id that is registered and usable wins; a configured id that is not
registered is WEB_PROVIDER_CONFIGURED_MISSING; a configured id registered but
unusable is WEB_PROVIDER_CONFIGURED_UNAVAILABLE; no id configured with exactly
one usable provider selects it; no id configured with several is
WEB_PROVIDER_AMBIGUOUS; no id configured with none is WEB_PROVIDER_UNAVAILABLE.

CONTEXT is the registration context a consumer passes with a provider, and the
context the launch environment falls back through.  CONFIGURATION is the row's
own configuration plist; ACTIVATE validates it and resolves the two pins.
ENVIRONMENT is the launch environment capability the operational overrides are
read from, NIL when the composition supplies none — the inherited process
environment then fills it, as `process.env' would upstream.  The class is a plain
CLOS object, not a Cordis service, because the adapter provides the instance under
the consumer-visible key and Cordis would otherwise try to activate it twice.")
  ((search-providers :initform (make-hash-table :test #'equal)
                     :accessor %search-providers)
   (fetch-providers :initform (make-hash-table :test #'equal)
                    :accessor %fetch-providers)
   (search-provider-id :initform nil :accessor %search-provider-id)
   (fetch-provider-id :initform nil :accessor %fetch-provider-id)
   (context :initarg :context :reader web-runtime-context)
   (configuration :initarg :configuration :initform nil
                  :reader web-runtime-configuration)
   (environment :initarg :environment :initform nil
                :reader web-runtime-environment)
   (disposers :initform '() :accessor web-runtime-disposers)))

(defun %environment-value (environment name)
  "ENVIRONMENT's value for NAME, or NIL when no layer supplies it."
  (when environment
    (let ((entry (launch-environment-get environment name)))
      (and entry (launch-environment-entry-value entry)))))

(defmethod activate ((runtime web-runtime))
  "Validate the configuration, then resolve the two provider pins.

The registries are built by the class's initforms rather than here, so a provider
whose own service activates before this one still registers into the same table
and the start order cannot silently drop it.  The service owns no registration of
its own; every provider registration is an effect on the caller's context, so the
disposer list starts empty and DEACTIVATE keeps the same contract."
  (let* ((configuration (%resolve-config
                         (web-runtime-configuration runtime)))
         (environment (or (web-runtime-environment runtime)
                          (let ((context (web-runtime-context runtime)))
                            (when context (launch-environment-of context))))))
    (setf (%search-provider-id runtime)
          (or (getf configuration :search-provider)
              (%environment-value environment +search-provider-env+))
          (%fetch-provider-id runtime)
          (or (getf configuration :fetch-provider)
              (%environment-value environment +fetch-provider-env+))
          (web-runtime-disposers runtime) '())
    runtime))

(defmethod deactivate ((runtime web-runtime))
  "Run every disposer this service owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because a
provider registration belongs to the registering context, not to this service.
The registries are left in place: an object that is reloaded keeps the
registrations its callers still hold, and a stale registration's own disposer
removes only its own entry."
  (dolist (dispose (reverse (web-runtime-disposers runtime)))
    (funcall dispose))
  (setf (web-runtime-disposers runtime) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun %register-provider (runtime ctx store provider)
  "Insert PROVIDER into STORE, answering its synchronous disposer.

A duplicate id in the same capability kind is refused with
WEB_DUPLICATE_PROVIDER.  The registration is a fiber-scoped effect on CTX — the
registering context, standing in for the original's traceable `this.ctx' — so a
dispose of the contributing fiber unregisters the provider (the HMR-safety
property the original's test proves)."
  (declare (ignore runtime))
  (let ((id (web-provider-id provider)))
    (when (gethash id store)
      (error 'web-error
             :message (format nil "a web provider with id \"~a\" is already registered" id)
             :code "WEB_DUPLICATE_PROVIDER"))
    (let ((dispose (cordis:context-effect
                    ctx
                    (lambda ()
                      (setf (gethash id store) provider)
                      (lambda () (remhash id store)))
                    "web.registerProvider()")))
      ;; The effect's disposer is synchronous fire-and-forget; discard its value.
      (lambda () (funcall dispose) nil))))

(defun web-runtime-register-search-provider (runtime ctx provider)
  "Register search-capable PROVIDER through CTX, answering its disposer."
  (%register-provider runtime ctx (%search-providers runtime) provider))

(defun web-runtime-register-fetch-provider (runtime ctx provider)
  "Register fetch-capable PROVIDER through CTX, answering its disposer."
  (%register-provider runtime ctx (%fetch-providers runtime) provider))

;;; ---------------------------------------------------------------------------
;;; Execution
;;; ---------------------------------------------------------------------------

(defun %resolve-provider (store configured-id available-p)
  "Resolve the selected provider from STORE, or signal the matching WEB-ERROR."
  (if configured-id
      (let ((provider (gethash configured-id store)))
        (unless provider
          (error 'web-error
                 :message (format nil "configured web provider \"~a\" is not registered"
                                  configured-id)
                 :code "WEB_PROVIDER_CONFIGURED_MISSING"))
        (unless (funcall available-p provider)
          (error 'web-error
                 :message (format nil "configured web provider \"~a\" is registered but unavailable"
                                  configured-id)
                 :code "WEB_PROVIDER_CONFIGURED_UNAVAILABLE"))
        provider)
      (let ((usable (loop for provider being the hash-values of store
                          when (funcall available-p provider)
                            collect provider)))
        (cond ((null usable)
               (error 'web-error
                      :message "no usable web provider is registered"
                      :code "WEB_PROVIDER_UNAVAILABLE"))
              ((null (cdr usable)) (car usable))
              (t
               (error 'web-error
                      :message (format nil "multiple usable web providers are registered (~{~a~^, ~}); configure one explicitly"
                                       (sort (mapcar #'web-provider-id usable) #'string<))
                      :code "WEB_PROVIDER_AMBIGUOUS"))))))

(defun %cap-sources (result max-results)
  "Enforce MAX-RESULTS on RESULT: truncate its sources and flag the cut."
  (let ((sources (web-search-result-sources result)))
    (if (or (null max-results) (<= (length sources) max-results))
        result
        (make-web-search-result
         :content (web-search-result-content result)
         :sources (subseq sources 0 max-results)
         :truncated t))))

(defun web-runtime-search (runtime request &optional signal)
  "Run one search through the selected provider, capping its sources."
  (let ((provider (%resolve-provider (%search-providers runtime)
                                    (%search-provider-id runtime)
                                    #'web-search-provider-available-p)))
    (%cap-sources (web-search-provider-search provider request signal)
                  (web-search-request-max-results request))))

(defun %selected-provider-ready (select ready-p llm-provider)
  "Whether the provider SELECT answers can authenticate for LLM-PROVIDER.

A selection failure answers T: the operation itself reports that failure with a
structured WEB-ERROR, which is more useful than hiding the tool because the
deployment misconfigured a provider."
  (handler-case
      (let ((provider (funcall select)))
        (funcall ready-p provider llm-provider))
    (web-error () t)))

(defun web-runtime-fetch-ready-p (runtime &optional llm-provider)
  "Whether the provider `fetch' would select can authenticate for LLM-PROVIDER.

Makes no network call and never throws, which is what lets a tool admission
condition ask it per step."
  (%selected-provider-ready
   (lambda ()
     (%resolve-provider (%fetch-providers runtime)
                        (%fetch-provider-id runtime)
                        #'web-fetch-provider-available-p))
   #'web-fetch-provider-ready-p
   llm-provider))

(defun web-runtime-search-ready-p (runtime &optional llm-provider)
  "Whether the provider `search' would select can authenticate for LLM-PROVIDER."
  (%selected-provider-ready
   (lambda ()
     (%resolve-provider (%search-providers runtime)
                        (%search-provider-id runtime)
                        #'web-search-provider-available-p))
   #'web-search-provider-ready-p
   llm-provider))

(defun web-runtime-fetch (runtime request &optional signal)
  "Retrieve one URL through the selected provider.

A non-2xx response is a result, not a throw; the provider decides that."
  (let ((provider (%resolve-provider (%fetch-providers runtime)
                                    (%fetch-provider-id runtime)
                                    #'web-fetch-provider-available-p)))
    (web-fetch-provider-fetch provider request signal)))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's provider operations are generic functions over its own
;;; provider classes, and its four registry accessors are the storage its plain
;;; `web-runtime-*' functions read.  Specializing all of them on the native
;;; classes makes the legacy operations work on the object the tree provides
;;; under the shared service name, so a consumer that has not switched its
;;; imports keeps working while the row is swapped.  Native consumers call the
;;; functions above instead; both spellings see the same state.
;;;
;;; The legacy package is intentionally still a dependency of this system: it is
;;; the home of +WEB-SERVICE-NAME+ and of these generic functions, which is what
;;; lets one symbol serve both spellings.  The bridge goes away with it.

(defmethod eikonal.harness.web.web:web-provider-id ((provider web-provider))
  (web-provider-id provider))

(defmethod eikonal.harness.web.web:web-search-provider-available-p
    ((provider web-search-provider))
  (web-search-provider-available-p provider))

(defmethod eikonal.harness.web.web:web-search-provider-search
    ((provider web-search-provider) request &optional signal)
  (web-search-provider-search provider request signal))

(defmethod eikonal.harness.web.web:web-search-provider-ready-p
    ((provider web-search-provider) &optional llm-provider)
  (web-search-provider-ready-p provider llm-provider))

(defmethod eikonal.harness.web.web:web-fetch-provider-available-p
    ((provider web-fetch-provider))
  (web-fetch-provider-available-p provider))

(defmethod eikonal.harness.web.web:web-fetch-provider-ready-p
    ((provider web-fetch-provider) &optional llm-provider)
  (web-fetch-provider-ready-p provider llm-provider))

(defmethod eikonal.harness.web.web:web-fetch-provider-fetch
    ((provider web-fetch-provider) request &optional signal)
  (web-fetch-provider-fetch provider request signal))

;; The legacy plain functions read and write the registry slots through these
;; four generic accessors, so both a reader and a SETF method are needed.

(defmethod eikonal.harness.web.web::%search-providers ((runtime web-runtime))
  (%search-providers runtime))

(defmethod (setf eikonal.harness.web.web::%search-providers)
    (value (runtime web-runtime))
  (setf (%search-providers runtime) value))

(defmethod eikonal.harness.web.web::%fetch-providers ((runtime web-runtime))
  (%fetch-providers runtime))

(defmethod (setf eikonal.harness.web.web::%fetch-providers)
    (value (runtime web-runtime))
  (setf (%fetch-providers runtime) value))

(defmethod eikonal.harness.web.web::%search-provider-id ((runtime web-runtime))
  (%search-provider-id runtime))

(defmethod (setf eikonal.harness.web.web::%search-provider-id)
    (value (runtime web-runtime))
  (setf (%search-provider-id runtime) value))

(defmethod eikonal.harness.web.web::%fetch-provider-id ((runtime web-runtime))
  (%fetch-provider-id runtime))

(defmethod (setf eikonal.harness.web.web::%fetch-provider-id)
    (value (runtime web-runtime))
  (setf (%fetch-provider-id runtime) value))

;;; ---------------------------------------------------------------------------
;;; The other direction of the bridge
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so a composition can still hand a native
;;; consumer the legacy service object — the standard driver mounts `row "web"
;;; "web-runtime"' while the search and fetch providers are already native
;;; services.  The native protocol functions therefore dispatch their four
;;; registry accessors onto the legacy class too, so the two spellings share one
;;; table during the transition: the native functions above run unchanged over
;;; whichever object the tree provides under +WEB-SERVICE-NAME+.
;;;
;;; The provider protocol is bridged both ways for the same reason.  A native
;;; provider handed to the legacy seam dispatches the legacy generics through the
;;; methods above; a legacy provider handed to the native seam dispatches the
;;; native generics through the methods below.  Both directions go away with the
;;; legacy package.

(defmethod %search-providers ((runtime eikonal.harness.web.web:web-runtime))
  (eikonal.harness.web.web::%search-providers runtime))

(defmethod (setf %search-providers)
    (value (runtime eikonal.harness.web.web:web-runtime))
  (setf (eikonal.harness.web.web::%search-providers runtime) value))

(defmethod %fetch-providers ((runtime eikonal.harness.web.web:web-runtime))
  (eikonal.harness.web.web::%fetch-providers runtime))

(defmethod (setf %fetch-providers)
    (value (runtime eikonal.harness.web.web:web-runtime))
  (setf (eikonal.harness.web.web::%fetch-providers runtime) value))

(defmethod %search-provider-id ((runtime eikonal.harness.web.web:web-runtime))
  (eikonal.harness.web.web::%search-provider-id runtime))

(defmethod (setf %search-provider-id)
    (value (runtime eikonal.harness.web.web:web-runtime))
  (setf (eikonal.harness.web.web::%search-provider-id runtime) value))

(defmethod %fetch-provider-id ((runtime eikonal.harness.web.web:web-runtime))
  (eikonal.harness.web.web::%fetch-provider-id runtime))

(defmethod (setf %fetch-provider-id)
    (value (runtime eikonal.harness.web.web:web-runtime))
  (setf (eikonal.harness.web.web::%fetch-provider-id runtime) value))

(defmethod web-provider-id ((provider eikonal.harness.web.web:web-provider))
  (eikonal.harness.web.web:web-provider-id provider))

(defmethod web-search-provider-available-p
    ((provider eikonal.harness.web.web:web-search-provider))
  (eikonal.harness.web.web:web-search-provider-available-p provider))

(defmethod web-search-provider-search
    ((provider eikonal.harness.web.web:web-search-provider) request &optional signal)
  (eikonal.harness.web.web:web-search-provider-search provider request signal))

(defmethod web-search-provider-ready-p
    ((provider eikonal.harness.web.web:web-search-provider) &optional llm-provider)
  (eikonal.harness.web.web:web-search-provider-ready-p provider llm-provider))

(defmethod web-fetch-provider-available-p
    ((provider eikonal.harness.web.web:web-fetch-provider))
  (eikonal.harness.web.web:web-fetch-provider-available-p provider))

(defmethod web-fetch-provider-ready-p
    ((provider eikonal.harness.web.web:web-fetch-provider) &optional llm-provider)
  (eikonal.harness.web.web:web-fetch-provider-ready-p provider llm-provider))

(defmethod web-fetch-provider-fetch
    ((provider eikonal.harness.web.web:web-fetch-provider) request &optional signal)
  (eikonal.harness.web.web:web-fetch-provider-fetch provider request signal))

(defmethod cordis:service-ctx ((runtime web-runtime))
  "The registration context, so a legacy caller that reads SERVICE-CTX answers it.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (web-runtime-context runtime))
