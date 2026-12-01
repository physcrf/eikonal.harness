;;;; index.lisp --- register the public HTTP(S) fetch provider with the web seam
;;;;
;;;; Port of `packages/web/web-fetch-http/src/index.ts'.  It contributes to the
;;;; `ctx.web' registry without owning the service: config shape, limit
;;;; validation, and provider registration.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `export const name', `export const inject', `export const Config', and
;;;;     `apply(ctx, config)' become WEB-FETCH-HTTP-SERVICE.  The registration
;;;;     context, the web seam instance, the HTTP transport capability, and the
;;;;     row's configuration are constructor arguments, so no field resolves a
;;;;     service through `cordis:context-get'.  ACTIVATE validates the
;;;;     configuration, builds the provider, registers it with the seam, and
;;;;     keeps the registration's disposer; DEACTIVATE withdraws it in reverse.
;;;;   The transport is a constructor capability
;;;;     The provider's `:fetch' option still defaults to
;;;;     EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST, but the composition now hands the
;;;;     transport to the service constructor.  The configuration's own `:fetch'
;;;;     field is kept as the fallback the source schema defines, so a call that
;;;;     passes only configuration behaves as before.
;;;;   The config schema gains the transport field
;;;;     `Config' validates the five upstream fields.  A sixth, `:fetch', is a
;;;;     loose field carrying the transport the port needs where the original calls
;;;;     the platform's `fetch'; without either constructor argument or field
;;;;     EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST stands.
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

(in-package #:eikonal.harness.native.web-fetch-http)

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
  "The service's configuration shape: the provider's limits, its `User-Agent',
and the transport seam, all defaulted.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's configuration slot."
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
  "Validate CONFIG and project it into the option plist the provider serves its fetches with.

The original's `Config' schema fills every defaulted field and refuses a value of
the wrong type, which is what the plugin channel did before activation; the five
numeric fields are then checked by the original's own assertions, so a refused
limit still carries the source's message.  Every field is defaulted, so a caller
that skips the schema still gets a complete option plist."
  (multiple-value-bind (validated issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    (let ((max-response-bytes (or (getf validated :max-response-bytes)
                                  +default-max-response-bytes+))
          (max-body-chars (or (getf validated :max-body-chars) +default-max-body-chars+))
          (timeout-ms (or (getf validated :timeout-ms) +default-timeout-ms+))
          (max-redirects (or (getf validated :max-redirects) +default-max-redirects+))
          (user-agent (or (getf validated :user-agent) +default-user-agent+)))
      (%assert-positive-finite "maxResponseBytes" max-response-bytes)
      (%assert-positive-finite "maxBodyChars" max-body-chars)
      (%assert-timeout-ms timeout-ms)
      (%assert-non-negative-integer "maxRedirects" max-redirects)
      (list :max-response-bytes max-response-bytes
            :max-body-chars max-body-chars
            :timeout-ms timeout-ms
            :max-redirects max-redirects
            :user-agent user-agent
            :fetch (getf validated :fetch)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +web-fetch-http-inject+ (list +web-service-name+)
  :test #'equalp
  :documentation "The services this module requires, in the original's order.

The native service takes the web seam instance as a constructor argument; this
constant is the dependency spelling a composition row writes.")

(defun register-web-fetch-http (context web configuration fetch)
  "Validate CONFIGURATION, build the provider, and register it with WEB.

CONTEXT is the registration context the seam files the registration's disposer
on.  FETCH is the HTTP transport capability the composition supplies; when it is
NIL the configuration's own `:fetch' field stands, which is the source schema's
transport seam.  Answers (VALUES PROVIDER DISPOSERS); every limit is validated
before the provider is built, so an unusable configuration registers nothing."
  (let ((options (%resolve-limits configuration)))
    (when fetch
      (setf (getf options :fetch) fetch))
    (let ((provider (make-http-fetch-provider options)))
      (values provider
              (list (web-runtime-register-fetch-provider web context provider))))))

(define-service web-fetch-http-service
    (:documentation
     "The anonymous public HTTP(S) fetch provider, registered with the web seam.

CONTEXT is the registration context; WEB is the web seam instance the provider is
registered into; FETCH is the HTTP transport capability every request goes
through; CONFIGURATION is the row's own configuration plist.  All four are
constructor arguments, so the composition wires the dependencies instead of the
service resolving a service through a context.  ACTIVATE validates the
configuration, builds the provider, registers it, and keeps the registration's
disposer; DEACTIVATE withdraws it in reverse order.")
  ((context :initarg :context :reader web-fetch-http-service-context)
   (web :initarg :web :reader web-fetch-http-service-web)
   (fetch :initarg :fetch :initform nil :reader web-fetch-http-service-fetch)
   (configuration :initarg :configuration :initform nil
                  :reader web-fetch-http-service-configuration)
   (provider :initform nil :accessor web-fetch-http-service-provider)
   (disposers :initform '() :accessor web-fetch-http-service-disposers)))

(defmethod activate ((service web-fetch-http-service))
  "Build the provider over the configured limits and register it with the seam.

The configuration is validated first, so a deployment with an unusable field
registers nothing at all.  The provider is built once: unlike the search
provider, a fetch has no settings section to re-read, so no per-call thunk is
needed."
  (multiple-value-bind (provider disposers)
      (register-web-fetch-http (web-fetch-http-service-context service)
                               (web-fetch-http-service-web service)
                               (web-fetch-http-service-configuration service)
                               (web-fetch-http-service-fetch service))
    (setf (web-fetch-http-service-provider service) provider
          (web-fetch-http-service-disposers service) disposers))
  service)

(defmethod deactivate ((service web-fetch-http-service))
  "Withdraw the provider registration, in reverse order.

The seam's registration is a context effect, so its disposer unregisters the
provider; running the list backwards is the native lifetime's contract and keeps
a future second registration honest."
  (dolist (dispose (reverse (web-fetch-http-service-disposers service)))
    (funcall dispose))
  (setf (web-fetch-http-service-disposers service) '())
  (values))
