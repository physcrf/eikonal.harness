;;;; config.lisp --- the pruning budgets, the marker, and the measure
;;;;
;;;; Port of `compaction-tool-result-pruner/src/config.ts'.  The marker, the
;;;; low-friction defaults, the code-point measure, and the resolution that
;;;; validates one configuration and rejects a stale key or an impossible budget.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The marker is built by FORMAT, because `"\n"' is not a newline in Common Lisp
;;;;     `'\n\n[... tool result middle pruned ...]\n\n'' is what the original
;;;;     writes.  A Common Lisp string literal's `\n' is the letter n — a
;;;;     backslash escapes the next character — so the marker is written with
;;;;     `~2%', which emits exactly two newlines and nothing else.
;;;;   The key set is keyword keys
;;;;     `thresholdChars', `headChars', and `tailChars' are the wire's camelCase
;;;;     names; this port spells configuration keys as keywords, so they are
;;;;     `:THRESHOLD-CHARS', `:HEAD-CHARS', and `:TAIL-CHARS'.  A refusal names the
;;;;     offending key as the keyword it is, which is the port's rendering
;;;;     elsewhere (`~(~s~)' rather than the original's quoted wire name).
;;;;   `assertPositiveInteger' and its siblings are one condition class
;;;;     Every refusal — the unknown key, each scalar, and the
;;;;     head + marker + tail budget — is a TOOL-RESULT-PRUNER-CONFIG-ERROR whose
;;;;     message is the text the original threw.  A bare `Error' carries no type,
;;;;     so the class is new information rather than a ported shape.
;;;;   `.step(1)' is the integer test stated by name
;;;;     Every field is `.step(1)' upstream, which admits only integers, and
;;;;     `Number.isInteger' is the hedge the hand-written resolution takes.  A
;;;;     Common Lisp number can be a ratio or a float, so integrality is tested
;;;;     with `integerp' — the reading EIKONAL.HARNESS.JOBS.TOOL-JOBS's own resolution
;;;;     records.
;;;;   `structuredClone' and `deepFreeze' are not carried
;;;;     The resolved value is a freshly built plist of integers.  Nothing can be
;;;;     reached through it to mutate in place, which is what the original's deep
;;;;     freeze is for; EIKONAL.HARNESS.UTIL.VALUES's deep freeze exists for structures it can.
;;;;
;;;; The native service resolves its budgets in ACTIVATE rather than in a Cordis
;;;; config validator, so `%RESOLVE-CONFIG' is kept only as the adapter from a
;;;; schemastery issue list to the framework's validation condition, which the
;;;; legacy plugin path used.  The native path calls RESOLVE-CONFIG directly.

(in-package #:eikonal.harness.native.compaction-tool-result-pruner)

;;; ---------------------------------------------------------------------------
;;; The marker and the defaults
;;; ---------------------------------------------------------------------------

(defparameter +prune-marker+
  (format nil "~2%[... tool result middle pruned ...]~2%")
  "The fixed marker substituted for every removed middle span.

Two newlines, the bracketed notice, and two newlines again — written with `~2%'
because a Common Lisp string literal cannot spell a newline as `\n'.")

(defparameter +defaults+
  (list :threshold-chars 8192 :head-chars 4096 :tail-chars 1024)
  "Low-friction defaults for coding-agent tool output.

A parameter rather than a constant because SBCL compares a constant's new value
with the old one by EQL when it reloads a fasl, and this plist is a fresh cons each
time.")

(alexandria:define-constant +config-keys+ '(:threshold-chars :head-chars :tail-chars)
  :test #'equalp
  :documentation "The complete public configuration key set, as this port spells it.")

;;; ---------------------------------------------------------------------------
;;; The measure
;;; ---------------------------------------------------------------------------

(defun code-point-length (text)
  "Count the Unicode code points in TEXT.

A Common Lisp string is a sequence of characters, each one code point, so its
length is already the count `Array.from(text).length' answers; no surrogate pair
can exist in one, which is what the original's `Array.from' is for."
  (length text))

;;; ---------------------------------------------------------------------------
;;; The resolved budgets
;;; ---------------------------------------------------------------------------

(defun config-threshold-chars (config)
  "CONFIG's prune threshold in Unicode code points."
  (getf config :threshold-chars))

(defun config-head-chars (config)
  "CONFIG's maximum retained leading Unicode code points."
  (getf config :head-chars))

(defun config-tail-chars (config)
  "CONFIG's maximum retained trailing Unicode code points."
  (getf config :tail-chars))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :threshold-chars
         (schemastery:schema-default (schemastery:schema-min (schemastery:schema-number) 1)
                                     (config-threshold-chars +defaults+))
         :head-chars
         (schemastery:schema-default (schemastery:schema-min (schemastery:schema-number) 0)
                                     (config-head-chars +defaults+))
         :tail-chars
         (schemastery:schema-default (schemastery:schema-min (schemastery:schema-number) 0)
                                     (config-tail-chars +defaults+))))
  "The plugin's configuration shape, the counterpart of the original's `Config'.

The native service does not route its configuration through Cordis, so this
schema is kept as the declaration a composition can validate a row with; ACTIVATE
calls the hand-written RESOLVE-CONFIG below, which is where integrality and the
head + marker + tail budget are refused by name.")

(defun %config-error (message)
  "Signal a configuration refusal carrying MESSAGE, the original's text."
  (error 'tool-result-pruner-config-error :message message))

(defun resolve-config (config)
  "Resolve and validate the pruning budgets, answering a detached plist.

CONFIG is a keyword-keyed plist.  The key set is checked first, so a stale key
fails loudly; unstated fields take +DEFAULTS+; each scalar must be the integer the
budgets need; and the emitted head + marker + tail must fit the threshold, which
is what makes one pruning pass converge.  Signals TOOL-RESULT-PRUNER-CONFIG-ERROR
for every refusal, carrying the text the original threw."
  (loop for tail = config then (cddr tail)
        while (consp tail)
        unless (member (car tail) +config-keys+)
          do (%config-error
              (format nil
                      "ToolResultPruneConfig: unknown key ~(~s~) (allowed: thresholdChars, headChars, tailChars)"
                      (car tail))))
  (let* ((threshold (or (getf config :threshold-chars)
                        (config-threshold-chars +defaults+)))
         (head (or (getf config :head-chars) (config-head-chars +defaults+)))
         (tail (or (getf config :tail-chars) (config-tail-chars +defaults+))))
    (unless (and (integerp threshold) (plusp threshold))
      (%config-error
       (format nil "ToolResultPruneConfig: thresholdChars (~a) must be a positive integer"
               threshold)))
    (unless (and (integerp head) (not (minusp head)))
      (%config-error
       (format nil "ToolResultPruneConfig: headChars (~a) must be a non-negative integer" head)))
    (unless (and (integerp tail) (not (minusp tail)))
      (%config-error
       (format nil "ToolResultPruneConfig: tailChars (~a) must be a non-negative integer" tail)))
    (let ((emitted (+ head (code-point-length +prune-marker+) tail)))
      (when (> emitted threshold)
        (%config-error
         (format nil
                 "ToolResultPruneConfig: headChars + marker + tailChars (~a) must be at most thresholdChars (~a)"
                 emitted threshold))))
    (list :threshold-chars threshold :head-chars head :tail-chars tail)))

(defun %resolve-config (config)
  "Validate CONFIG, re-signalling every issue as the framework's config refusal.

The legacy Cordis plugin path validated through +CONFIG-SCHEMA+ and threw this
condition; the native service calls RESOLVE-CONFIG in ACTIVATE instead.  Kept as
the adapter between the declared schema and the framework's condition, so a
composition that still validates through the schema reports the same way."
  (multiple-value-bind (value issues) (schemastery:schema-validate +config-schema+ config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))
