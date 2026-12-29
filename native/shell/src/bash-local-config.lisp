;;;; config.lisp --- the environment overrides, the configuration, and the assertions
;;;;
;;;; Copied from `shell/bash-local/src/config.lisp'.  The executor's settings are
;;;; the same: the model-friendly terminal environment, the five numeric limits,
;;;; and the two assertions the schema cannot state.  What changed is the shape.
;;;;
;;;; Three differences from the copied file:
;;;;
;;;;   The configuration is a DEFCONFIG object
;;;;     The composition entry validates through a typed configuration object,
;;;;     and the executor reads the normalized plist RESOLVE-CONFIGURATION
;;;;     answers, because the live settings section layers a plist over it.  The
;;;;     settings seam takes a native schema object, so CONFIG-SCHEMA->SCHEMA
;;;;     projects the same DEFCONFIG fields for SETTINGS-REGISTER; the two
;;;;     consumers read one declaration.
;;;;   Configuration keys are hyphenated
;;;;     `timeoutMs' is `:TIMEOUT-MS' here, `maxSpillBytes' is `:MAX-SPILL-BYTES',
;;;;     and so on, which is how this port spells every multi-word key.
;;;;   An environment override is an alist
;;;;     `{ NO_COLOR: '1', … }' is an alist of (NAME . VALUE), the shape the
;;;;     subprocess seam merges, and MERGE-ENV layers the three maps the original
;;;;     spread in the same later-wins order.
;;;;
;;;; The grace-period timer bound is not checked, as in the copied file: LOG.MD's
;;;; §4.4 records that this port does not carry Node's `MAX_TIMER_DELAY_MS', so
;;;; the check has no counterpart and the five numeric checks remain.

(in-package #:eikonal.harness.native.bash-local)

;;; ---------------------------------------------------------------------------
;;; The model-friendly environment
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +env-overrides+ '(("NO_COLOR" . "1")
    ("TERM" . "dumb")
    ("PAGER" . "cat")
    ("GIT_PAGER" . "cat"))
  :test #'equalp
  :documentation "Model-friendly environment overrides: disable colors, pagers, and interactive
terminal features that would garble tool output.

The same set Codex hardcodes; Claude Code achieves it via TERM=dumb.  Merged first
into the spawn's explicit env, so a trusted caller's own entry still wins, and the
subprocess service applies its credential scrub independently.")

(alexandria:define-constant +default-grace-ms+ 3000
  :test #'equalp
  :documentation "The default SIGTERM→SIGKILL grace period, matching OpenCode's 3s.")

(defparameter +default-max-spill-bytes+ (* 64 1024 1024)
  "The default per-stream spill-file cap.")

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------
;;; `:CWD' has no default on purpose: the process working directory is resolved
;;; in SHELL-RESOLVE, so an omitted cwd stays distinguishable from a stated one.

(defconfig bash-local-config
  ((cwd
    :type :string
    :documentation
    "The working directory an execution defaults to, or NIL for the process cwd
resolved at run time.")
   (timeout-ms :type :number :default 120000
               :documentation "The default command timeout in milliseconds.")
   (max-timeout-ms :type :number :default 600000
                   :documentation "The request-timeout ceiling in milliseconds.")
   (max-output-bytes :type :number :default 64000
                     :documentation "The retained-output byte budget.")
   (max-spill-bytes :type :number :default 67108864
                    :documentation "The per-stream spill-file byte cap.")
   (grace-ms :type :number :default 3000
             :documentation "The SIGTERM-to-SIGKILL grace period in milliseconds.")))

(defparameter +settings-schema+
  (config-schema->schema bash-local-config-schema)
  "The native schema of the `bash' settings section.

Derived from the same DEFCONFIG declaration the composition entry validates
against, because SETTINGS-REGISTER and SETTINGS-DESCRIBE take a native schema
object rather than the typed configuration model.")

;;; ---------------------------------------------------------------------------
;;; The assertions
;;; ---------------------------------------------------------------------------

(defun assert-positive-finite (name value)
  "Refuse VALUE unless it is a positive finite number, naming it NAME.

Signals INVALID-CONFIG-NUMBER-ERROR.  NAME is the original's own field spelling,
so the sentence keeps the caller-facing name."
  (unless (and (realp value)
               (or (not (floatp value))
                   (and (not (sb-ext:float-nan-p value))
                        (not (sb-ext:float-infinity-p value))))
               (plusp value))
    (error 'invalid-config-number-error :name name))
  value)

(defun assert-serviceable-bash-config (config)
  "Refuse a resolved config section this executor could not run with.

The five numeric limits are checked here rather than by the schema, because the
schema expresses neither `positive and finite' nor the timer bound.  A stored
settings value is refused where it is written instead of failing at the next
command.  Signals INVALID-CONFIG-NUMBER-ERROR naming the field that cannot be
used."
  (assert-positive-finite "timeoutMs" (getf config :timeout-ms))
  (assert-positive-finite "maxTimeoutMs" (getf config :max-timeout-ms))
  (assert-positive-finite "maxOutputBytes" (getf config :max-output-bytes))
  (assert-positive-finite "maxSpillBytes" (getf config :max-spill-bytes))
  (assert-positive-finite "graceMs" (getf config :grace-ms))
  config)

(defun resolve-configuration (configuration)
  "Answer the settings the executor runs with from validated CONFIGURATION.

CONFIGURATION is the DEFCONFIG object the composition built.  A refused
configuration signals before any slot is written, so a failed construction
leaves no half-configured executor behind.  The answer is a fresh plist, so a
caller's configuration data is never mutated.  It is also the base layer the
optional `bash' settings section is resolved over."
  (let ((cwd (bash-local-config-cwd configuration)))
    (assert-serviceable-bash-config
     (append (when cwd (list :cwd cwd))
             (list :timeout-ms (bash-local-config-timeout-ms configuration)
                   :max-timeout-ms (bash-local-config-max-timeout-ms configuration)
                   :max-output-bytes (bash-local-config-max-output-bytes configuration)
                   :max-spill-bytes (bash-local-config-max-spill-bytes configuration)
                   :grace-ms (bash-local-config-grace-ms configuration))))))
