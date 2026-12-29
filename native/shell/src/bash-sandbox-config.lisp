;;;; config.lisp --- the environment overrides, the schema, and the assertions
;;;;
;;;; Copied from `shell/bash-local/src/config.lisp', because the native executor
;;;; carries the local spawn mechanics itself.  The row configuration and its
;;;; resolved bounds live here instead, so the native system has no dependency on
;;;; the Cordis executor class.
;;;;
;;;; Two differences from the copied file:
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

(defun %optional-string-p (value)
  "Whether VALUE is a string or states nothing."
  (or (null value) (stringp value)))

(deftype optional-string ()
  '(satisfies %optional-string-p))

(defconfig bash-sandbox-executor-config
  ((cwd
    :type optional-string :default nil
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
  "Check the numeric bounds of validated CONFIGURATION and answer its settings.

A refused configuration signals before any slot is written, so a failed
construction leaves no half-configured executor behind.  The answer is a fresh
plist, so a caller's configuration data is never mutated."
  (assert-serviceable-bash-config
   (list :cwd (bash-sandbox-executor-config-cwd configuration)
         :timeout-ms (bash-sandbox-executor-config-timeout-ms configuration)
         :max-timeout-ms (bash-sandbox-executor-config-max-timeout-ms configuration)
         :max-output-bytes (bash-sandbox-executor-config-max-output-bytes configuration)
         :max-spill-bytes (bash-sandbox-executor-config-max-spill-bytes configuration)
         :grace-ms (bash-sandbox-executor-config-grace-ms configuration))))
