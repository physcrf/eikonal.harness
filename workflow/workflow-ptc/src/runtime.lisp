;;;; runtime.lisp --- what a workflow script may ask for
;;;;
;;;; Port of the pure half of `packages/workflow/workflow-ptc/src/runtime.ts': the `agent()`
;;;; options bag a script may pass, the label a call gets when it passes none, the two caps
;;;; that stop a runaway script, and the fatality rule `parallel()`/`pipeline()` branch on.
;;;;
;;;; Differences from the original:
;;;;   An options bag is a string-keyed plist
;;;;     A script's object arrives as JSON, so its members keep their wire names.  The
;;;;     resolved bag is the port's own keyword plist.
;;;;   Errors are conditions
;;;;     `WORKFLOW-ERROR' carries the code and the fatality flag, which is what the
;;;;     combinators consult instead of catching an `instanceof'.

(in-package #:eikonal.harness.workflow.workflow-ptc)

(defparameter +workflow-error-codes+
  '("SCRIPT_PARSE" "META_INVALID" "INVALID_ARGUMENT" "UNSUPPORTED_OPTION"
    "UNSUPPORTED_SCHEMA" "AGENT_CAP" "ITEM_CAP" "AGENT_START" "AGENT_RESULT"
    "RESULT_UNSERIALIZABLE" "CANCELLED")
  "Every fatal code a workflow failure may carry.

Every one is fatal: a typo'd option or a tripped cap must kill the script loudly, and only a
child run's ordinary failure — which is not a `WORKFLOW-ERROR` at all — becomes a per-item
null.")

(defparameter +supported-agent-options+
  '("label" "phase" "schema" "provider" "model")
  "The members `agent()` accepts.")

(defparameter +deferred-agent-options+
  '("effort" "isolation" "agentType")
  "The members this engine names explicitly as deferred when a script passes them.")

(define-condition workflow-error (error)
  ((code :initarg :code :reader workflow-error-code)
   (message-text :initarg :message-text :reader workflow-error-message)
   (fatal :initarg :fatal :initform t :reader workflow-error-fatal-p))
  (:report (lambda (condition stream)
             (write-string (workflow-error-message condition) stream))))

(defun fatal-workflow-error-p (condition)
  "Whether CONDITION is a workflow error the combinators must propagate.

`parallel()` and `pipeline()` map an ordinary child failure to `null`; a fatal error — every
`WORKFLOW-ERROR` is one — must abort the whole script instead."
  (and (typep condition 'workflow-error) (workflow-error-fatal-p condition)))

(defun %error (code control &rest arguments)
  (error 'workflow-error :code code :message-text (apply #'format nil control arguments)))

;;; ---------------------------------------------------------------------------
;;; The agent() options bag
;;;;

(defun read-agent-options (options)
  "OPTIONS validated and normalized into `(:label … :phase … :provider … :model … :schema …)'.

The supported set is closed on purpose: a script that passes `effort' or `isolation' is asking
for something this engine does not implement, and saying so — rather than ignoring the member —
is what keeps a workflow's behaviour predictable from its source."
  (let ((options (or options '())))
    (unless (or (null options) (consp options))
      (%error "INVALID_ARGUMENT" "agent() options must be an object"))
    (dolist (entry (loop for (key nil) on options by #'cddr collect key))
      (cond
        ((member entry +supported-agent-options+ :test #'equal) nil)
        ((member entry +deferred-agent-options+ :test #'equal)
         (%error "UNSUPPORTED_OPTION"
                 "agent() option \"~a\" is deferred and not supported by this engine (supported: label, phase, schema, provider, model)"
                 entry))
        (t (%error "UNSUPPORTED_OPTION"
                   "agent() option \"~a\" is not recognized (supported: label, phase, schema, provider, model)"
                   entry))))
    (dolist (key '("label" "phase" "provider" "model"))
      (let ((value (eikonal.harness.util.json:json-object-field options key)))
        (when (and value (not (stringp value)))
          (%error "INVALID_ARGUMENT" "agent() option \"~a\" must be a string" key))))
    (let ((schema (eikonal.harness.util.json:json-object-field options "schema")))
      (append
       (loop for (wire key) in '(("label" :label) ("phase" :phase)
                                 ("provider" :provider) ("model" :model))
             for value = (eikonal.harness.util.json:json-object-field options wire)
             when value append (list key value))
       (when schema (list :schema schema))))))

(defun default-label (prompt)
  "The display label a call gets when the script passes none: its first line, at most 48 chars.

A prompt's first line is what a human wrote it for; anything longer is cut with an ellipsis so a
progress list stays readable."
  (let* ((newline (position #\Newline prompt))
         (line (if newline (subseq prompt 0 newline) prompt)))
    (if (<= (length line) 48)
        line
        (concatenate 'string (subseq line 0 47) "…"))))

(defun output-text (blocks)
  "The text BLOCKS carry, joined without separators.

Only text blocks contribute: a child's tool calls and reasoning are not its answer."
  (format nil "~{~a~}"
          (loop for block across (coerce blocks 'vector)
                when (equal (eikonal.harness.util.json:json-object-field block "type") "text")
                  collect (or (eikonal.harness.util.json:json-object-field block "text") ""))))

;;; ---------------------------------------------------------------------------
;;; The caps
;;;;

(defun assert-agent-cap (started limit)
  "Refuse a run that has reached LIMIT started agents.

The cap is a runaway-loop backstop, not a resource policy: a script that hits it is almost
always recursing, so the refusal says what to raise if the scale was intended."
  (when (>= started limit)
    (%error "AGENT_CAP"
            "this run reached its total agent cap (~a) — a runaway-loop backstop; raise the applicable maxTotalAgents limit if the scale is intentional"
            limit)))

(defun assert-item-cap (count limit hook)
  "Refuse HOOK's COUNT items when they exceed LIMIT."
  (when (> count limit)
    (%error "ITEM_CAP"
            "~a received ~a items — over the per-call cap (~a); split the work or raise maxItemsPerCall in the engine config"
            hook count limit)))

;;; ---------------------------------------------------------------------------
;;; phase() and log()
;;;;

(defun check-phase (title)
  "TITLE validated as a phase label, answering it."
  (unless (and (stringp title) (plusp (length title)))
    (%error "INVALID_ARGUMENT" "phase() requires a non-empty title string"))
  title)

(defun check-log (message)
  "MESSAGE validated as a log line, answering it."
  (unless (stringp message)
    (%error "INVALID_ARGUMENT" "log() requires a message string"))
  message)
