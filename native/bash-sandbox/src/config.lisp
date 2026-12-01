;;;; config.lisp --- the environment overrides, the schema, and the assertions
;;;;
;;;; Copied from `shell/bash-local/src/config.lisp', because the native executor
;;;; carries the local spawn mechanics itself.  What the sandbox-consuming source
;;;; imported from that module — `+config-schema+' and `validate-config' — is here
;;;; instead, so the native system has no dependency on the Cordis executor class.
;;;;
;;;; Three differences from the copied file:
;;;;
;;;;   The schema is a plain SCHEMASTERy object, not a DEFCONFIG view
;;;;     The source's config view was a class because bash-local read the same
;;;;     settings section at every command.  This executor's configuration is a
;;;;     constructor argument, resolved once when the service is constructed, so a
;;;;     validated plist is all it needs; the write path to a settings document is
;;;;     not part of the sandbox executor's contract.
;;;;   Configuration keys are hyphenated
;;;;     `timeoutMs' is `:TIMEOUT-MS' here, `maxSpillBytes' is `:MAX-SPILL-BYTES',
;;;;     and so on, which is how this port spells every multi-word key.
;;;;   An environment override is an alist
;;;;     `{ NO_COLOR: '1', … }' is an alist of (NAME . VALUE), the shape the
;;;;     subprocess seam merges, and MERGE-ENV layers the three maps the original
;;;;     spread in the same later-wins order.
;;;;
;;;; The grace-period timer bound is not checked, as in the copied file: LOG.MD's
;;;; §4.4 records that this port does not carry Node's `MAX_TIMER_DELAY_MS`, so the
;;;; check has no counterpart and the four numeric checks remain.

(in-package #:eikonal.harness.native.bash-sandbox)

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
;;; The configuration schema
;;; ---------------------------------------------------------------------------
;;; `:CWD' has no schema default on purpose: the process working directory is
;;; resolved in RESOLVE, so an omitted cwd stays distinguishable from a stated one.
;;; A member with no default is dropped when its key is absent, which is the same
;;; reading the sandbox-policy schema states for its workspace root.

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

The row states the same limits the source's inherited config declared: a 120s
default timeout capped at 10 minutes, a 64 KiB retained-output budget, a 64 MiB
per-stream spill cap, and a 3s SIGTERM→SIGKILL grace period.  `:CWD' is optional
and, when absent, the working directory fills in at resolve time.")

(defun validate-config (config)
  "Validate CONFIG against the executor's schema.

Answers the schema's own `(VALUES OUTPUT ISSUES)' pair: OUTPUT is the normalized
configuration, and ISSUES is NIL on success."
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

The five numeric limits are checked here rather than by the schema, because the
schema expresses neither `positive and finite' nor the timer bound.  Signals
INVALID-CONFIG-NUMBER-ERROR naming the field that cannot be used."
  (assert-positive-finite "timeoutMs" (getf config :timeout-ms))
  (assert-positive-finite "maxTimeoutMs" (getf config :max-timeout-ms))
  (assert-positive-finite "maxOutputBytes" (getf config :max-output-bytes))
  (assert-positive-finite "maxSpillBytes" (getf config :max-spill-bytes))
  (assert-positive-finite "graceMs" (getf config :grace-ms))
  config)

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer the settings the executor runs with.

A refused configuration signals before any slot is written, so a failed
construction leaves no half-configured executor behind.  The answer is a fresh
plist, so a caller's configuration data is never mutated."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    (assert-serviceable-bash-config (copy-list validated))))
