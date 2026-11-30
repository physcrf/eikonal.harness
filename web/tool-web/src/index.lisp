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
;;;;   The plugin is a DEFPLUGIN function
;;;;     `export const name', `export const inject', `export const Config', and
;;;;     `apply(ctx, config)' are one Cordis plugin here.  CORDIS:DEFPLUGIN
;;;;     registers the metadata on the function's name symbol, so the name a
;;;;     configuration row writes is that symbol's hyphenated form and the inject
;;;;     list is read at load time.
;;;;   A rejected field is a named condition
;;;;     `assertPositiveInteger' throws a plain `Error'.  Here the refusal is
;;;;     TOOL-WEB-CONFIG-ERROR, carrying the original's message verbatim, so the
;;;;     field it names is still the one a reader sees.
;;;;   Defaults are materialized on both entry paths
;;;;     `Config' fills every defaulted field before `apply'.  The port keeps that
;;;;     schema, and APPLY-TOOL-WEB also reads each field with its default, so a
;;;;     direct call that skips the schema still gets a complete configuration —
;;;;     and an explicit JSON false (`search: false') is told from an omission by
;;;;     the key's presence, which is the presence test the value model needs.

(in-package #:eikonal.harness.web.tool-web)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-web-name+ "tool-web"
  :test #'equalp
  :documentation "The plugin's registered name, as the original's `name' export spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string
on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +tool-web-inject+ (list +tool-runtime-service-name+
        +web-service-name+
        +system-prompt-service-name+)
  :test #'equalp
  :documentation "The services the web tool suite requires, in the original's order.")

(alexandria:define-constant +default-web-tool-timeout-ms+ 30000
  :test #'equalp
  :documentation "Default cooperative tool-call timeout budget (ms) for the web tools.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list
    :search (schemastery:schema-default (schemastery:schema-boolean) t)
    :fetch (schemastery:schema-default (schemastery:schema-boolean) t)
    :search-max-results
    (schemastery:schema-default (schemastery:schema-number) +web-search-max-results+)
    :search-max-queries
    (schemastery:schema-default (schemastery:schema-number) +web-search-max-queries+)
    :search-summary-max-chars
    (schemastery:schema-default (schemastery:schema-number)
                                +web-search-summary-max-chars+)
    :fetch-timeout-ms
    (schemastery:schema-default (schemastery:schema-number) +default-web-tool-timeout-ms+)
    :search-timeout-ms
    (schemastery:schema-default (schemastery:schema-number) +default-web-tool-timeout-ms+)
    :fetch-max-output-chars
    (schemastery:schema-default (schemastery:schema-number) +default-fetch-max-output-chars+)))
  "The plugin's configuration shape: which tools to register, the search bounds,
the per-tool budgets, and the fetch output cap.

The schema states the shape and the defaults only.  A count or budget that is not
a positive integer is refused by APPLY-TOOL-WEB with TOOL-WEB-CONFIG-ERROR, a
condition a caller can route on, rather than by the schema with a generic
validation error.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %config-field (config key default)
  "CONFIG's KEY, or DEFAULT when CONFIG omits it.

Presence, not truth, decides: this model spells JSON false as NIL, so an explicit
`search: false' must not collapse into the default the way `or' would collapse it."
  (let ((tail (member key config)))
    (if tail (second tail) default)))

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is a positive integer, naming NAME as upstream does."
  (unless (and (integerp value) (>= value 1))
    (error 'tool-web-config-error
           :message (format nil "tool-web: ~a must be a positive integer" name))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun apply-tool-web (ctx config)
  "Register the enabled web tools.

`search'/`fetch' default to true; a deployment that wants only one disables the
other in config.  Each tool's cooperative timeout budget is attached to the
definition, so the tool-call timeout policy can enforce it."
  (let ((search (if (member :search config) (getf config :search) t))
        (fetch (if (member :fetch config) (getf config :fetch) t))
        (search-max-results (%config-field config :search-max-results
                                           +web-search-max-results+))
        (search-max-queries (%config-field config :search-max-queries
                                           +web-search-max-queries+))
        (search-summary-max-chars (%config-field config :search-summary-max-chars
                                                 +web-search-summary-max-chars+))
        (fetch-timeout-ms (%config-field config :fetch-timeout-ms
                                         +default-web-tool-timeout-ms+))
        (search-timeout-ms (%config-field config :search-timeout-ms
                                          +default-web-tool-timeout-ms+))
        (fetch-max-output-chars (%config-field config :fetch-max-output-chars
                                               +default-fetch-max-output-chars+)))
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
    (when search
      (apply-web-search-tool ctx search-max-results search-max-queries
                             search-timeout-ms (and fetch t)
                             search-summary-max-chars))
    (when fetch
      (apply-web-fetch-tool ctx fetch-timeout-ms fetch-max-output-chars))
    nil))

(cordis:defplugin-class tool-web () ()
  :inject +tool-web-inject+
  :config #'validate-config)

(defmethod cordis:activate ((plugin tool-web) scope)
  "Register the model-facing web tools and their prompt guidance.

The inject list makes activation conditional on the three services the tools
read, and the config schema states the shape a deployment supplies."
  (declare (ignore scope))
  (apply-tool-web (cordis:lifecycle-plugin-ctx plugin)
                  (cordis:lifecycle-plugin-config plugin)))
