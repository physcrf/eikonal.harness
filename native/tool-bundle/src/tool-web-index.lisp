;;;; index.lisp --- the model-facing web tools over the web seam
;;;;
;;;; Port of `packages/web/tool-web/src/index.ts'.  This package owns schemas,
;;;; validation, prompt guidance, limits, and presentation, never concrete
;;;; providers.  Enablement controls tool registration; an enabled tool remains
;;;; visible when its provider is unavailable and fails with a structured error
;;;; at execution time.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with its `:inject' list and `CONFIG' validator becomes
;;;;     TOOL-WEB-SERVICE: the tool registry, the web seam, and the prompt
;;;;     registry are constructor arguments, and the registration context is the
;;;;     instance's own slot, so no tool body, condition, or prompt projection
;;;;     resolves a service through a context lookup.  ACTIVATE registers the
;;;;     enabled tools, their guidance, and the fetch admission condition and
;;;;     keeps every disposer; DEACTIVATE withdraws them in reverse.
;;;;   The configuration is resolved by the service, not by the plugin channel
;;;;     `defplugin-class :config' ran VALIDATE-CONFIG before activation, and
;;;;     REGISTER-TOOL-WEB is that validation plus the registration, called from
;;;;     ACTIVATE so an unusable field mounts nothing.
;;;;   A rejected field is a named condition
;;;;     `assertPositiveInteger' throws a plain `Error'.  Here the refusal is
;;;;     TOOL-WEB-CONFIG-ERROR, carrying the original's message verbatim, so the
;;;;     field it names is still the one a reader sees.
;;;;   Defaults are materialized on both entry paths
;;;;     `Config' fills every defaulted field before `apply'.  The port keeps that
;;;;     schema, and REGISTER-TOOL-WEB also reads each field with its default, so
;;;;     a direct call that skips the schema still gets a complete configuration —
;;;;     and an explicit JSON false (`search: false') is told from an omission by
;;;;     the key's presence, which is the presence test the value model needs.

(in-package #:eikonal.harness.native.tool-web)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-web-name+ "tool-web"
  :test #'equalp
  :documentation "The module's registered name, as the original's `name' export spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string
on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +tool-web-inject+ (list +tool-runtime-service-name+
        +web-service-name+
        +system-prompt-service-name+)
  :test #'equalp
  :documentation "The services the web tool suite requires, in the original's order.

A list rather than a vector: the inject resolver reads a list as service names and
refuses anything else.  The native service takes the three instances as
constructor arguments; this constant is the row's dependency spelling.")

(alexandria:define-constant +default-web-tool-timeout-ms+ 30000
  :test #'equalp
  :documentation "Default cooperative tool-call timeout budget (ms) for the web tools.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defconfig tool-web-config
  ((search
    :type :boolean :default t
    :documentation "Whether the `web_search' tool is registered.")
   (fetch
    :type :boolean :default t
    :documentation "Whether the `web_fetch' tool is registered.")
   (search-max-results
    :type :number :default 8
    :documentation "The maximum sources one search result carries.")
   (search-max-queries
    :type :number :default 4
    :documentation "The maximum queries one search call accepts.")
   (search-summary-max-chars
    :type :number :default 800
    :documentation "The maximum characters of generated summary text.")
   (fetch-timeout-ms
    :type :number :default 30000
    :documentation "The fetch tool's cooperative timeout budget.")
   (search-timeout-ms
    :type :number :default 30000
    :documentation "The search tool's cooperative timeout budget.")
   (fetch-max-output-chars
    :type :number :default 200000
    :documentation "The maximum characters one fetch result renders.")))

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is a positive integer, naming NAME as upstream does."
  (unless (and (integerp value) (>= value 1))
    (error 'tool-web-config-error
           :message (format nil "tool-web: ~a must be a positive integer" name))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-tool-web (ctx services config)
  "Register the enabled web tools and answer their disposers, in registration order.

CTX is the registration context; SERVICES is the plist of the tool registry, the
web seam, and the prompt registry instances the tools and their guidance read, so
the composition wires the dependencies instead of the module looking them up.
The enabled tools' cooperative timeout budgets are attached to their definitions,
so the tool-call timeout policy can enforce them.

`search'/`fetch' default to true; a deployment that wants only one disables the
other in config.  Every field is validated before a single registration, so an
unusable configuration leaves the registries untouched."
  (dolist (key '(:tools :web :prompts))
    (unless (getf services key)
      (error "tool-web: the ~a service was not supplied" key)))
  (let ((search (tool-web-config-search config))
        (fetch (tool-web-config-fetch config))
        (search-max-results (tool-web-config-search-max-results config))
        (search-max-queries (tool-web-config-search-max-queries config))
        (search-summary-max-chars
          (tool-web-config-search-summary-max-chars config))
        (fetch-timeout-ms (tool-web-config-fetch-timeout-ms config))
        (search-timeout-ms (tool-web-config-search-timeout-ms config))
        (fetch-max-output-chars
          (tool-web-config-fetch-max-output-chars config)))
    (%assert-positive-integer "searchMaxResults" search-max-results)
    (%assert-positive-integer "searchMaxQueries" search-max-queries)
    ;; The summary cap is a count of characters, and `0' is the documented way to
    ;; turn it off, so it is validated as a non-negative integer.
    (unless (and (integerp search-summary-max-chars) (>= search-summary-max-chars 0))
      (error 'tool-web-config-error
             :message "tool-web: searchSummaryMaxChars must be a non-negative integer"))
    (%assert-positive-integer "fetchTimeoutMs" fetch-timeout-ms)
    (%assert-positive-integer "searchTimeoutMs" search-timeout-ms)
    (%assert-positive-integer "fetchMaxOutputChars" fetch-max-output-chars)
    (append
     (when search
       (apply-web-search-tool ctx services search-max-results search-max-queries
                              search-timeout-ms (and fetch t)
                              search-summary-max-chars))
     (when fetch
       (apply-web-fetch-tool ctx services fetch-timeout-ms fetch-max-output-chars)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-web-service
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.web:+web-service-name+
           eikonal.harness.native.system-prompt:+system-prompt-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The model-facing `web_search' and `web_fetch' tools and their guidance.

CONTEXT is the registration context; SERVICES is the plist of the tool registry,
the web seam, and the prompt registry instances the tools and their projections
read, so the composition wires the dependencies instead of the service looking
them up.  ACTIVATE resolves the configuration, registers the enabled tools and
their guidance, and keeps every disposer; DEACTIVATE withdraws them in reverse
order.")
  ((context :initarg :context :reader tool-web-service-context)
   (services :initarg :services :reader tool-web-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-web-service-configuration)))

(defmethod activate ((service tool-web-service))
  "Register the enabled web tools and their prompt guidance.

The configuration is validated first, so a deployment with an unusable field
registers nothing at all."
  (service-add-disposers
   service
   (register-tool-web (tool-web-service-context service)
                      (tool-web-service-services service)
                      (tool-web-service-configuration service)))
  service)
