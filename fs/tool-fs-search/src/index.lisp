;;;; index.lisp --- the filesystem discovery tool suite plugin
;;;;
;;;; Port of `fs/tool-fs-search/src/index.ts'.  This single plugin registers both
;;;; the `glob' and `grep' tools over the subprocess seam; the plugin injects
;;;; `tools', `systemPrompt', and `subprocess' — deliberately NOT `fs' — and reads
;;;; `spillStore' opportunistically because formatted-result spill is optional.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The config schema is SCHEMA-OBJECT, and the plugin is one DEFPLUGIN
;;;;     `export const name', `inject', `Config', and `apply' are one Cordis plugin
;;;;     whose name symbol's hyphenated form is the id a configuration row writes.
;;;;     `sampleOverCapGlobResults' is required; the rest declare their defaults.
;;;;   `apply' is REGISTER-TOOL-FS-SEARCH
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding, so the entry
;;;;     point is REGISTER-TOOL-FS-SEARCH; the plugin calls the same function.
;;;;   The `graceMs <= MAX_TIMER_DELAY_MS' check is not ported
;;;;     LOG.MD §4.4 records that this port does not carry `MAX_TIMER_DELAY_MS':
;;;;     SBCL's timers take a real and have no such ceiling, so the bound has no
;;;;     counterpart.  The positive-integer checks all remain.
;;;;   The positive-integer check refuses a float spelling
;;;;     `Number.isInteger(1.0)' is true in JavaScript; this port's check is
;;;;     `INTEGERP', so a JSON number spelled `30000.0' would be refused.  No
;;;;     decimal spelling of a cap appears in a deployment config, and the check's
;;;;     message names the field either way.

(in-package #:eikonal.harness.fs.tool-fs-search)

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :sample-over-cap-glob-results
         (schemastery:schema-required (schemastery:schema-boolean))
         :glob-max-results
         (schemastery:schema-default (schemastery:schema-number) +glob-max-results+)
         :grep-max-matches
         (schemastery:schema-default (schemastery:schema-number) +grep-max-matches+)
         :grep-max-line-bytes
         (schemastery:schema-default (schemastery:schema-number) +grep-max-line-bytes+)
         :search-meta-max-bytes
         (schemastery:schema-default (schemastery:schema-number) +search-meta-max-bytes+)
         :raw-output-max-bytes
         (schemastery:schema-default (schemastery:schema-number) +raw-output-max-bytes+)
         :grace-ms
         (schemastery:schema-default (schemastery:schema-number) +search-grace-ms+)
         :stderr-max-bytes
         (schemastery:schema-default (schemastery:schema-number) +search-stderr-max-bytes+)
         :timeout-ms
         (schemastery:schema-default (schemastery:schema-number) +search-timeout-ms+)))
  "The plugin's configuration shape.

`:SAMPLE-OVER-CAP-GLOB-RESULTS' is required because an over-cap glob page is an
explicit deployment choice; every other field declares the default the original
declares, so an omitted key resolves to the same value and an explicit false is
kept as false.")

(defun check-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun assert-positive-integer (name value)
  "Refuse VALUE unless it is a positive integer, naming the upstream field NAME."
  (unless (and (integerp value) (plusp value))
    (error 'invalid-config-value-error
           :name name
           :message (format nil "tool-fs-search: ~a must be a positive integer"
                            name))))

(defun %glob-caps (config)
  "The resolved `glob' caps from the defaulted CONFIG."
  (list :sample-over-cap-glob-results
        (and (getf config :sample-over-cap-glob-results) t)
        :max-results (getf config :glob-max-results)
        :max-meta-bytes (getf config :search-meta-max-bytes)
        :raw-output-max-bytes (getf config :raw-output-max-bytes)
        :grace-ms (getf config :grace-ms)
        :stderr-max-bytes (getf config :stderr-max-bytes)
        :timeout-ms (getf config :timeout-ms)))

(defun %grep-caps (config)
  "The resolved `grep' caps from the defaulted CONFIG."
  (list :max-matches (getf config :grep-max-matches)
        :max-line-bytes (getf config :grep-max-line-bytes)
        :max-meta-bytes (getf config :search-meta-max-bytes)
        :raw-output-max-bytes (getf config :raw-output-max-bytes)
        :grace-ms (getf config :grace-ms)
        :stderr-max-bytes (getf config :stderr-max-bytes)
        :timeout-ms (getf config :timeout-ms)))

(defun register-tool-fs-search (ctx config)
  "Register the `glob' and `grep' discovery tools through CTX.

CONFIG is the schema-resolved plugin configuration.  Every cap is asserted to be a
positive integer before either tool is registered, because retention and timeout
arithmetic on a zero or fractional cap misbehaves silently."
  (assert-positive-integer "globMaxResults" (getf config :glob-max-results))
  (assert-positive-integer "grepMaxMatches" (getf config :grep-max-matches))
  (assert-positive-integer "grepMaxLineBytes" (getf config :grep-max-line-bytes))
  (assert-positive-integer "searchMetaMaxBytes" (getf config :search-meta-max-bytes))
  (assert-positive-integer "rawOutputMaxBytes" (getf config :raw-output-max-bytes))
  (assert-positive-integer "graceMs" (getf config :grace-ms))
  (assert-positive-integer "stderrMaxBytes" (getf config :stderr-max-bytes))
  (assert-positive-integer "timeoutMs" (getf config :timeout-ms))
  (apply-glob-tool ctx (%glob-caps config))
  (apply-grep-tool ctx (%grep-caps config))
  nil)

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class tool-fs-search () ()
  :inject (list +tool-runtime-service-name+
                +system-prompt-service-name+
                +subprocess-service-name+)
  :config #'check-config)

(defmethod cordis:activate ((plugin tool-fs-search) scope)
  "Load the filesystem discovery tool plugin: register `glob' and `grep'.

Registration is unconditional: upstream's packaged ripgrep binary is always
available, and this port resolves the system `rg' at each call, so a missing one
fails the search rather than the composition."
  (declare (ignore scope))
  (register-tool-fs-search (cordis:lifecycle-plugin-ctx plugin)
                           (cordis:lifecycle-plugin-config plugin)))
