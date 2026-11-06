;;;; config.lisp --- the environment overrides, the schema, and the assertions
;;;;
;;;; Port of the `ENV_OVERRIDES' constant, the two default constants, the `Config'
;;;; schema, `assertPositiveFinite', and `assertServiceableBashConfig' of
;;;; `shell/bash-local/src/index.ts'.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `timeoutMs' is `:TIMEOUT-MS' here, `maxSpillBytes' is `:MAX-SPILL-BYTES',
;;;;     and so on, which is how this port spells every multi-word key.
;;;;   An environment override is an alist
;;;;     `{ NO_COLOR: '1', … }' is an alist of (NAME . VALUE), the shape the
;;;;     subprocess seam merges, and MERGE-ENV layers the three maps the original
;;;;     spread in the same later-wins order.
;;;;   The grace-period timer bound is not checked
;;;;     `assertServiceableBashConfig' upstream refuses a `graceMs' above
;;;;     `MAX_TIMER_DELAY_MS', Node's `setTimeout' ceiling.  LOG.MD's §4.4 records
;;;;     that this port does not carry that constant — SBCL's timers take a real
;;;;     and have no such ceiling — so the check has no counterpart and is omitted;
;;;;     the four positive-finite checks remain.

(in-package #:eikonal.harness.shell.bash-local)

;;; ---------------------------------------------------------------------------
;;; The model-friendly environment
;;; ---------------------------------------------------------------------------

(defparameter +env-overrides+
  '(("NO_COLOR" . "1")
    ("TERM" . "dumb")
    ("PAGER" . "cat")
    ("GIT_PAGER" . "cat"))
  "Model-friendly environment overrides: disable colors, pagers, and interactive
terminal features that would garble tool output.

The same set Codex hardcodes; Claude Code achieves it via TERM=dumb.  Merged first
into the spawn's explicit env, so a trusted caller's own entry still wins, and the
subprocess service applies its credential scrub independently.")

(defparameter +default-grace-ms+ 3000
  "The default SIGTERM→SIGKILL grace period, matching OpenCode's 3s.")

(defparameter +default-max-spill-bytes+ (* 64 1024 1024)
  "The default per-stream spill-file cap.")

;;; ---------------------------------------------------------------------------
;;; The configuration schema
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :cwd (schemastery:schema-string)
         :timeout-ms (schemastery:schema-default (schemastery:schema-number) 120000)
         :max-timeout-ms (schemastery:schema-default (schemastery:schema-number) 600000)
         :max-output-bytes (schemastery:schema-default (schemastery:schema-number) 64000)
         :max-spill-bytes (schemastery:schema-default (schemastery:schema-number)
                                                      +default-max-spill-bytes+)
         :grace-ms (schemastery:schema-default (schemastery:schema-number)
                                               +default-grace-ms+)))
  "The executor's configuration shape.

`:CWD' has no schema default on purpose: the process working directory is resolved
in RESOLVE, so an omitted cwd is distinguishable from a stated one.")

(defun validate-config (config)
  "Validate CONFIG against the executor's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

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

The four numeric limits are checked here rather than by the schema, because the
schema expresses neither `positive and finite' nor the timer bound.  A stored
settings value is refused where it is written instead of failing at the next
command.  See this file's header for the omitted timer-bound check.

Signals INVALID-CONFIG-NUMBER-ERROR naming the field that cannot be used."
  (assert-positive-finite "timeoutMs" (getf config :timeout-ms))
  (assert-positive-finite "maxTimeoutMs" (getf config :max-timeout-ms))
  (assert-positive-finite "maxOutputBytes" (getf config :max-output-bytes))
  (assert-positive-finite "maxSpillBytes" (getf config :max-spill-bytes))
  (assert-positive-finite "graceMs" (getf config :grace-ms))
  config)
;;; ---------------------------------------------------------------------------
;;; The resolved executor configuration
;;; ---------------------------------------------------------------------------

(defclass bash-local-config ()
  ((cwd :initarg :cwd :initform nil :reader bash-local-config-cwd)
   (timeout-ms :initarg :timeout-ms :initform nil :reader bash-local-config-timeout-ms)
   (max-timeout-ms :initarg :max-timeout-ms :initform nil
                   :reader bash-local-config-max-timeout-ms)
   (max-output-bytes :initarg :max-output-bytes :initform nil
                     :reader bash-local-config-max-output-bytes)
   (max-spill-bytes :initarg :max-spill-bytes :initform nil
                    :reader bash-local-config-max-spill-bytes)
   (grace-ms :initarg :grace-ms :initform nil :reader bash-local-config-grace-ms))
  (:documentation
   "The shell executor's resolved configuration, as an object.

The composition entry and the settings section are both wire plists; this object
is read from whichever source is currently authoritative, so the executor's
resolve/spawn paths never touch the plist."))

(defun bash-local-config-p (value)
  "Whether VALUE is a BASH-LOCAL-CONFIG."
  (typep value 'bash-local-config))

(defun make-bash-local-config (config)
  "Read CONFIG (object or plist) into a BASH-LOCAL-CONFIG."
  (if (bash-local-config-p config)
      config
      (flet ((field (key) (json-object-field config key)))
        (make-instance 'bash-local-config
                       :cwd (field :cwd)
                       :timeout-ms (field :timeout-ms)
                       :max-timeout-ms (field :max-timeout-ms)
                       :max-output-bytes (field :max-output-bytes)
                       :max-spill-bytes (field :max-spill-bytes)
                       :grace-ms (field :grace-ms)))))
