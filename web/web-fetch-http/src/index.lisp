;;;; index.lisp --- register the public HTTP(S) fetch provider with the web seam
;;;;
;;;; Port of `packages/web/web-fetch-http/src/index.ts'.  It contributes to the
;;;; `ctx.web' registry without owning the service: config shape, limit
;;;; validation, and provider registration.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `export const name', `export const inject', `export const Config', and
;;;;     `apply(ctx, config)' are one Cordis plugin here.  CORDIS:DEFPLUGIN
;;;;     registers the metadata on the function's name symbol, so the name a
;;;;     configuration row writes is that symbol's hyphenated form and the inject
;;;;     list is read at load time.
;;;;   The config schema gains the transport field
;;;;     `Config' validates the five upstream fields.  A sixth, `:fetch', is a
;;;;     loose field carrying the transport the port needs where the original calls
;;;;     the platform's `fetch'; without one EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST stands.
;;;;   A rejected limit is a named condition
;;;;     `assertPositiveFinite', `assertTimeoutMs', and `assertNonNegativeInteger'
;;;;     throw a plain `Error' upstream.  Here they signal WEB-FETCH-CONFIG-ERROR,
;;;;     the package-private condition in ERRORS.LISP; the message text is the
;;;;     original's, so the field it names is still the one a reader sees.
;;;;   `maxRedirects' is validated but unread
;;;;     The transport does not follow a redirect, and the provider has no
;;;;     dispatcher of its own to re-issue a hop, so the hop cap cannot bound
;;;;     anything (see PROVIDER.LISP).  The field is kept in the schema and
;;;;     validated, but no request consults it.
;;;;   The default `User-Agent' is unchanged
;;;;     `DEFAULT_USER_AGENT' keeps the original's explicit product agent string.

(in-package #:eikonal.harness.web.web-fetch-http)

;;; ---------------------------------------------------------------------------
;;; Defaults
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-user-agent+ "deepseek-harness/0.0.1 (+https://github.com/deepseek-ai)"
  :test #'equalp
  :documentation "Default `User-Agent': an explicit product agent, never a browser disguise.")

(alexandria:define-constant +default-max-response-bytes+ 5000000
  :test #'equalp
  :documentation "Default maximum response body size in bytes.")

(alexandria:define-constant +default-max-body-chars+ 100000
  :test #'equalp
  :documentation "Default maximum decoded body length in characters.")

(alexandria:define-constant +default-timeout-ms+ 30000
  :test #'equalp
  :documentation "Default fetch timeout in milliseconds, within the platform's timer range.")

(alexandria:define-constant +default-max-redirects+ 5
  :test #'equalp
  :documentation "Default maximum number of same-origin redirect hops to follow.")

(alexandria:define-constant +max-node-timer-delay-ms+ 2147483647
  :test #'equalp
  :documentation "The largest timer delay the platform honors, beyond which it coerces to 1 ms.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :max-response-bytes
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-max-response-bytes+)
         :max-body-chars
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-max-body-chars+)
         :timeout-ms
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-timeout-ms+)
         :max-redirects
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-max-redirects+)
         :user-agent
         (schemastery:schema-default (schemastery:schema-string)
                                     +default-user-agent+)
         ;; The transport seam, which upstream takes from the platform.  Loose,
         ;; so a host that states one in the composition entry keeps it; without
         ;; one the seam's own HTTP-REQUEST stands.
         :fetch (schemastery:schema-any)))
  "The plugin's configuration shape: the provider's limits, its `User-Agent',
and the transport seam, all defaulted.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; Limit validation
;;; ---------------------------------------------------------------------------

(defun %finite-positive-p (value)
  "Whether VALUE is a positive finite real, standing in for `Number.isFinite'
plus a positive bound.  A NaN fails the self-comparison; an infinity exceeds the
largest double float."
  (and (realp value)
       (= value value)
       (< 0 value)
       (<= value most-positive-double-float)))

(defun %assert-positive-finite (name value)
  "Refuse VALUE unless it is a positive finite number."
  (unless (%finite-positive-p value)
    (error 'web-fetch-config-error
           :message (format nil "web-fetch-http: ~a must be a positive finite number" name))))

(defun %assert-timeout-ms (value)
  "Refuse VALUE unless it is positive, finite, and within the timer range."
  (%assert-positive-finite "timeoutMs" value)
  (when (> value +max-node-timer-delay-ms+)
    (error 'web-fetch-config-error
           :message (format nil "web-fetch-http: timeoutMs must be no greater than ~d"
                            +max-node-timer-delay-ms+))))

(defun %assert-non-negative-integer (name value)
  "Refuse VALUE unless it is a non-negative integer."
  (unless (and (integerp value) (not (minusp value)))
    (error 'web-fetch-config-error
           :message (format nil "web-fetch-http: ~a must be a non-negative integer" name))))

(defun %resolve-limits (config)
  "Project CONFIG into the option plist the provider serves its fetches with.

Every field is defaulted, so a caller that skips the schema still gets a
complete option plist."
  (let ((max-response-bytes (or (getf config :max-response-bytes)
                                +default-max-response-bytes+))
        (max-body-chars (or (getf config :max-body-chars) +default-max-body-chars+))
        (timeout-ms (or (getf config :timeout-ms) +default-timeout-ms+))
        (max-redirects (or (getf config :max-redirects) +default-max-redirects+))
        (user-agent (or (getf config :user-agent) +default-user-agent+)))
    (%assert-positive-finite "maxResponseBytes" max-response-bytes)
    (%assert-positive-finite "maxBodyChars" max-body-chars)
    (%assert-timeout-ms timeout-ms)
    (%assert-non-negative-integer "maxRedirects" max-redirects)
    (list :max-response-bytes max-response-bytes
          :max-body-chars max-body-chars
          :timeout-ms timeout-ms
          :max-redirects max-redirects
          :user-agent user-agent
          :fetch (getf config :fetch))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class web-fetch-http () ()
  :inject (list +web-service-name+)
  :config #'validate-config)

(defmethod cordis:activate ((plugin web-fetch-http) scope)
  "Register the local HTTP(S) fetch provider with `ctx.web'.

The provider is built once: unlike the search provider, a fetch has no settings
section to re-read, so no per-call thunk is needed."
  (declare (ignore scope))
  (let ((ctx (cordis:lifecycle-plugin-ctx plugin)))
    (web-runtime-register-fetch-provider
     (cordis:context-get ctx +web-service-name+)
     ctx
     (make-http-fetch-provider
      (%resolve-limits (cordis:lifecycle-plugin-config plugin))))
    nil))
