;;;; index.lisp --- the filesystem discovery tool suite native service
;;;;
;;;; Port of `fs/tool-fs-search/src/index.ts'.  This single service registers both
;;;; the `glob' and `grep' tools over the subprocess seam; the service takes the
;;;; tool registry, the prompt registry, and the subprocess provider as
;;;; constructor arguments — deliberately NOT the filesystem — and takes the spill
;;;; store as an optional argument because formatted-result spill is optional.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The config schema is SCHEMA-OBJECT, and the plugin tail is a native service
;;;;     `export const name', `inject', `Config', and `apply' become
;;;;     TOOL-FS-SEARCH-SERVICE: the tool registry, the prompt registry, the
;;;;     subprocess provider, and the optional spill store are constructor
;;;;     arguments, and the registration context is the instance's own slot, so no
;;;;     tool body resolves a service through a context lookup.  ACTIVATE
;;;;     resolves the configuration, registers the enabled tools and their
;;;;     guidance, and keeps every disposer; DEACTIVATE withdraws them in reverse.
;;;;     `sampleOverCapGlobResults' is required; the rest declare their defaults.
;;;;   `apply' is REGISTER-TOOL-FS-SEARCH
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding, so the entry
;;;;     point is REGISTER-TOOL-FS-SEARCH; the service calls the same function.
;;;;   The `graceMs <= MAX_TIMER_DELAY_MS' check is not ported
;;;;     LOG.MD §4.4 records that this port does not carry `MAX_TIMER_DELAY_MS':
;;;;     SBCL's timers take a real and have no such ceiling, so the bound has no
;;;;     counterpart.  The positive-integer checks all remain.
;;;;   The positive-integer check refuses a float spelling
;;;;     `Number.isInteger(1.0)' is true in JavaScript; this port's check is
;;;;     `INTEGERP', so a JSON number spelled `30000.0' would be refused.  No
;;;;     decimal spelling of a cap appears in a deployment config, and the check's
;;;;     message names the field either way.

(in-package #:eikonal.harness.native.tool-fs-search)

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defconfig tool-fs-search-config
  ((sample-over-cap-glob-results
    :type :boolean :required t
    :documentation
    "Whether an over-cap glob page samples the modification-time-ordered head.")
   (glob-max-results
    :type :number :default 100
    :documentation "The maximum paths one glob result returns.")
   (grep-max-matches
    :type :number :default 250
    :documentation "The maximum matches one grep result returns.")
   (grep-max-line-bytes
    :type :number :default 2000
    :documentation "The maximum retained bytes of one grep line.")
   (search-meta-max-bytes
    :type :number :default 65536
    :documentation "The maximum metadata bytes one search result carries.")
   (raw-output-max-bytes
    :type :number :default 20000000
    :documentation "The maximum raw subprocess output retained.")
   (grace-ms
    :type :number :default 3000
    :documentation "The SIGTERM-to-SIGKILL grace period in milliseconds.")
   (stderr-max-bytes
    :type :number :default 65536
    :documentation "The maximum stderr bytes retained.")
   (timeout-ms
    :type :number :default 30000
    :documentation "The subprocess timeout in milliseconds.")))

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

(defun resolve-tool-fs-search-config (config)
  "Answer the deployment plist the service registers under from validated CONFIG.

The original plugin's `CONFIG' channel ran the schema before `apply', so an
omitted switch took its declared default.  ACTIVATE calls this first, which is
what makes an unusable cap register nothing at all."
  (list :sample-over-cap-glob-results
        (tool-fs-search-config-sample-over-cap-glob-results config)
        :glob-max-results (tool-fs-search-config-glob-max-results config)
        :grep-max-matches (tool-fs-search-config-grep-max-matches config)
        :grep-max-line-bytes (tool-fs-search-config-grep-max-line-bytes config)
        :search-meta-max-bytes
        (tool-fs-search-config-search-meta-max-bytes config)
        :raw-output-max-bytes
        (tool-fs-search-config-raw-output-max-bytes config)
        :grace-ms (tool-fs-search-config-grace-ms config)
        :stderr-max-bytes (tool-fs-search-config-stderr-max-bytes config)
        :timeout-ms (tool-fs-search-config-timeout-ms config)))

(defun register-tool-fs-search (ctx services config)
  "Register the `glob' and `grep' discovery tools through CTX.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, the subprocess provider, and the optional spill store the
composition supplies, so no tool body looks a service up.  CONFIG is the raw
deployment configuration, resolved here before anything registers.  Every cap is
asserted to be a positive integer before either tool is registered, because
retention and timeout arithmetic on a zero or fractional cap misbehaves silently.
Answers the disposers, in registration order, that withdraw what this call
started."
  (dolist (key '(:tools :prompts :subprocess))
    (unless (getf services key)
      (error "tool-fs-search: the ~a service was not supplied" key)))
  (let ((config (resolve-tool-fs-search-config config)))
    (assert-positive-integer "globMaxResults" (getf config :glob-max-results))
    (assert-positive-integer "grepMaxMatches" (getf config :grep-max-matches))
    (assert-positive-integer "grepMaxLineBytes" (getf config :grep-max-line-bytes))
    (assert-positive-integer "searchMetaMaxBytes" (getf config :search-meta-max-bytes))
    (assert-positive-integer "rawOutputMaxBytes" (getf config :raw-output-max-bytes))
    (assert-positive-integer "graceMs" (getf config :grace-ms))
    (assert-positive-integer "stderrMaxBytes" (getf config :stderr-max-bytes))
    (assert-positive-integer "timeoutMs" (getf config :timeout-ms))
    (append (apply-glob-tool ctx services (%glob-caps config))
            (apply-grep-tool ctx services (%grep-caps config)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-fs-search-inject+
    (list +tool-runtime-service-name+
          +system-prompt-service-name+
          +subprocess-service-name+)
  :test #'equalp
  :documentation "The required services the original plugin declared, in its own order.

A list rather than a vector: the inject resolver reads a list as service names.
The native service takes the instances as constructor arguments; this constant is
the row's dependency spelling.  The spill store is an optional instance the hosted
rule also passes, because the source resolved it per call and conditionally.")

(define-service tool-fs-search-service
    (:requires +tool-fs-search-inject+
     :mixins disposable-service-mixin
     :documentation
     "The model-facing `glob' and `grep' discovery tools and their prompt guidance.

CONTEXT is the registration context; SERVICES is the plist of the tool registry,
the prompt registry, the subprocess provider, and the optional spill store the
tools read, so the composition wires the dependencies instead of the tools looking
them up.  ACTIVATE resolves the configuration, registers both tools and their
guidance, and keeps every disposer; DEACTIVATE withdraws them in reverse order.")
  ((context :initarg :context :reader tool-fs-search-service-context)
   (services :initarg :services :reader tool-fs-search-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-fs-search-service-configuration)))

(defmethod activate ((service tool-fs-search-service))
  "Register the `glob' and `grep' tools and their prompt guidance.

The configuration is resolved first, so a deployment with an unusable cap
registers nothing at all."
  (service-add-disposers
   service
   (register-tool-fs-search (tool-fs-search-service-context service)
                            (tool-fs-search-service-services service)
                            (tool-fs-search-service-configuration service)))
  service)
