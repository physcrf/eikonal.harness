;;;; config.lisp --- Claude Code's event-to-matcher-group hook format
;;;;
;;;; Port of `packages/experimental/hooks-claude-code/src/config.ts': parse either
;;;; a settings object with a `hooks' key or a bare `hooks.json' event map into
;;;; the shared matcher groups, apply the two substitution tokens, and report the
;;;; non-command hooks that were skipped so the bridge can warn about them.
;;;;
;;;; Differences from the original:
;;;;   The parsed config is an alist
;;;;     `CLAUDE-CODE-HOOK-CONFIG' maps an event name to its matcher groups; the
;;;;     original uses a string-keyed record, which is the same mapping.
;;;;   An invalid matcher is a condition
;;;;     The original throws a SyntaxError; this port signals an
;;;;     INVALID-MATCHER-ERROR carrying the event and the diagnostic, so the bridge
;;;;     can reject the whole config before registering listeners.
;;;;   The JSON input is a wire object
;;;;     A parsed object is a string-keyed plist, so members are read with
;;;;     JSON-OBJECT-FIELD, and an array is a vector.

(in-package #:eikonal.harness.experimental.hooks-claude-code)

(defparameter +claude-events+
  '("SessionStart" "UserPromptSubmit" "PreToolUse" "PostToolUse" "Stop"
    "SubagentStart" "SubagentStop")
  "The events Claude Code's hook config may name.")

(defstruct (claude-code-hook-config (:constructor make-claude-code-hook-config (&key pairs)))
  "A parsed config: event name to its matcher groups, in config order."
  (pairs '()))

(defstruct (skipped-hook (:constructor make-skipped-hook (&key event type)))
  "A non-command hook that will not run."
  (event "" :type string)
  (type "" :type string))

(defstruct (parsed-claude-config (:constructor make-parsed-claude-config
                                   (&key config skipped)))
  "One config file parsed: the runnable groups and what was skipped."
  (config (make-claude-code-hook-config))
  (skipped '()))

(define-condition invalid-matcher-error (error)
  ((event :initarg :event :reader invalid-matcher-error-event)
   (diagnostic :initarg :diagnostic :reader invalid-matcher-error-diagnostic))
  (:report (lambda (condition stream)
             (format stream "~a on event ~s"
                     (invalid-matcher-error-diagnostic condition)
                     (invalid-matcher-error-event condition)))))

;;; ---------------------------------------------------------------------------
;;; Substitution
;;; ---------------------------------------------------------------------------

(defun substitute-command (command plugin-root project-dir)
  "COMMAND with the two substitution tokens replaced where a value is stated.

A token whose variable is unset stays verbatim, as the original leaves it."
  (let ((out command))
    (when plugin-root
      (setf out (ppcre:regex-replace-all
                 (ppcre:quote-meta-chars "${CLAUDE_PLUGIN_ROOT}") out plugin-root)))
    (when project-dir
      (setf out (ppcre:regex-replace-all
                 (ppcre:quote-meta-chars "${CLAUDE_PROJECT_DIR}") out project-dir)))
    out))

;;; ---------------------------------------------------------------------------
;;; Parsing
;;; ---------------------------------------------------------------------------

(defun %object (value)
  (and (json-object-p value) value))

(defun %array-of (object key)
  (let ((value (json-object-field object key)))
    (when (vectorp value) value)))

(defun %string-of (object key)
  (let ((value (json-object-field object key)))
    (when (stringp value) value)))

(defun %number-of (object key)
  (let ((value (json-object-field object key)))
    (when (numberp value) value)))

(defun %parse-hook (raw vars skipped-cell)
  "One raw hook as a COMMAND-HOOK, or NIL when it is skipped or malformed."
  (let ((hook (%object raw)))
    (when hook
      (let ((type (or (%string-of hook "type") "command")))
        (if (not (equal type "command"))
            (progn
              (push (make-skipped-hook :event (getf vars :event) :type type)
                    (car skipped-cell))
              nil)
            (let ((command (%string-of hook "command")))
              (when command
                (let ((timeout (%number-of hook "timeout")))
                  (make-command-hook
                   :command (substitute-command command
                                                (getf vars :plugin-root)
                                                (getf vars :project-dir))
                   :timeout-sec timeout)))))))))

(defun %parse-group (raw event vars skipped-cell)
  "One raw group as a MATCHER-GROUP, or NIL when it has no runnable hook.

Signals INVALID-MATCHER-ERROR when the group's matcher cannot be a pattern."
  (let ((group (%object raw)))
    (when group
      (let ((raw-hooks (%array-of group "hooks")))
        (when raw-hooks
          (let ((hooks '()))
            (loop for raw-hook across raw-hooks
                  for hook = (%parse-hook raw-hook (append (list :event event) vars) skipped-cell)
                  when hook do (push hook hooks))
            (when hooks
              (let ((matcher (unless (member event '("UserPromptSubmit" "Stop") :test #'equal)
                               (%string-of group "matcher"))))
                (let ((diagnostic (matcher-diagnostic matcher :claude-code)))
                  (when diagnostic
                    (error 'invalid-matcher-error
                           :event event :diagnostic diagnostic)))
                (make-matcher-group :matcher matcher
                                    :hooks (nreverse hooks))))))))))

(defun parse-claude-code-config (raw &key plugin-root project-dir)
  "Parse one Claude Code hook config.

RAW is either a settings object with a `hooks' member or a bare event map.
Answers a PARSED-CLAUDE-CONFIG; unsupported events and malformed entries are
ignored, non-command hooks are reported as skipped, and an invalid matcher signals
INVALID-MATCHER-ERROR."
  (let* ((root (%object raw))
         (hooks-map (and root (or (%object (json-object-field root "hooks")) root)))
         (pairs '())
         (skipped (list nil)))
    (when hooks-map
      (dolist (event +claude-events+)
        (let ((value (json-object-field hooks-map event)))
          (when (vectorp value)
            (let ((parsed '()))
              (loop for raw-group across value
                    for group = (%parse-group raw-group event
                                              (list :plugin-root plugin-root
                                                    :project-dir project-dir)
                                              skipped)
                    when group do (push group parsed))
              (when parsed
                (setf pairs (append pairs (list (cons event (nreverse parsed)))))))))))
    (make-parsed-claude-config
     :config (make-claude-code-hook-config :pairs pairs)
     :skipped (nreverse (car skipped)))))

(defun hooks-for-event (config event)
  "CONFIG's matcher groups for EVENT, in config order."
  (cdr (assoc event (claude-code-hook-config-pairs config) :test #'equal)))
