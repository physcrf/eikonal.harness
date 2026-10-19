;;;; config.lisp --- Codex's five-event hook subset
;;;;
;;;; Port of `packages/experimental/hooks-codex/src/config.ts': parse a wrapped or
;;;; bare Codex event map into the shared matcher groups.  Only synchronous
;;;; command hooks run; other types and `async: true' commands are recorded as
;;;; skipped with their reason.  Codex performs no command substitution.
;;;;
;;;; Differences from the original:
;;;;   The parsed config is an alist and a skip carries a reason
;;;;     Claude Code records the unsupported type; Codex records why (`unsupported
;;;;     "http" hook' or `async hook'), which is what a warning should say.
;;;;   An invalid matcher is a condition
;;;;     The original throws a SyntaxError; this port signals INVALID-MATCHER-ERROR
;;;;     so the bridge can reject the whole config before registering listeners.
;;;;   A timeout may use either spelling
;;;;     `timeout' or the `timeoutSec' alias, as the original accepts.

(in-package #:eikonal.harness.experimental.hooks-codex)

(defparameter +codex-events+
  '("PreToolUse" "PostToolUse" "SessionStart" "UserPromptSubmit" "Stop")
  "The five Codex hook points this bridge supports.")

(defstruct (codex-hook-config (:constructor make-codex-hook-config (&key pairs)))
  "A parsed config: event name to its matcher groups, in config order."
  (pairs '()))

(defstruct (skipped-codex-hook (:constructor make-skipped-codex-hook (&key event reason)))
  "A hook that will not run, with the reason a warning should state."
  (event "" :type string)
  (reason "" :type string))

(defstruct (parsed-codex-config (:constructor make-parsed-codex-config
                                (&key config skipped)))
  "One Codex config file parsed."
  (config (make-codex-hook-config))
  (skipped '()))

(define-condition invalid-matcher-error (error)
  ((event :initarg :event :reader invalid-matcher-error-event)
   (diagnostic :initarg :diagnostic :reader invalid-matcher-error-diagnostic))
  (:report (lambda (condition stream)
             (format stream "~a on event ~s"
                     (invalid-matcher-error-diagnostic condition)
                     (invalid-matcher-error-event condition)))))

;;; ---------------------------------------------------------------------------
;;; Parsing
;;; ---------------------------------------------------------------------------

(defun %object (value)
  (and (json-object-p value) value))

(defun %string-of (object key)
  (let ((value (json-object-field object key)))
    (when (stringp value) value)))

(defun %number-of (object key)
  (let ((value (json-object-field object key)))
    (when (numberp value) value)))

(defun %timeout-of (hook)
  "HOOK's timeout, accepting `timeout' or the `timeoutSec' alias."
  (or (%number-of hook "timeout")
      (%number-of hook "timeoutSec")))

(defun %parse-hook (raw event skipped-cell)
  "One raw hook as a COMMAND-HOOK, or NIL when it is skipped or malformed."
  (let ((hook (%object raw)))
    (when hook
      (let ((type (or (%string-of hook "type") "command")))
        (cond
          ((not (equal type "command"))
           (push (make-skipped-codex-hook
                  :event event
                  :reason (format nil "unsupported ~s hook" type))
                 (car skipped-cell))
           nil)
          ((eq (json-object-field hook "async") t)
           (push (make-skipped-codex-hook :event event :reason "async hook")
                 (car skipped-cell))
           nil)
          (t
           (let ((command (%string-of hook "command")))
             (when command
               (make-command-hook :command command :timeout-sec (%timeout-of hook))))))))))

(defun %parse-group (raw event skipped-cell)
  "One raw group as a MATCHER-GROUP, or NIL when it has no runnable hook."
  (let ((group (%object raw)))
    (when group
      (let ((raw-hooks (json-object-field group "hooks")))
        (when (vectorp raw-hooks)
          (let ((hooks '()))
            (loop for raw-hook across raw-hooks
                  for hook = (%parse-hook raw-hook event skipped-cell)
                  when hook do (push hook hooks))
            (when hooks
              (let ((matcher (unless (member event '("UserPromptSubmit" "Stop") :test #'equal)
                               (%string-of group "matcher"))))
                (let ((diagnostic (matcher-diagnostic matcher :codex)))
                  (when diagnostic
                    (error 'invalid-matcher-error
                           :event event :diagnostic diagnostic)))
                (make-matcher-group :matcher matcher
                                    :hooks (nreverse hooks))))))))))

(defun parse-codex-config (raw)
  "Parse one Codex hook config: a `{ hooks: … }' wrapper or the bare event map.

Answers a PARSED-CODEX-CONFIG; unsupported or asynchronous hooks are reported as
skipped with their reason, and an invalid matcher signals INVALID-MATCHER-ERROR."
  (let* ((root (%object raw))
         (hooks-map (and root (or (%object (json-object-field root "hooks")) root)))
         (pairs '())
         (skipped (list nil)))
    (when hooks-map
      (dolist (event +codex-events+)
        (let ((raw-groups (json-object-field hooks-map event)))
          (when (vectorp raw-groups)
            (let ((parsed '()))
              (loop for raw-group across raw-groups
                    for group = (%parse-group raw-group event skipped)
                    when group do (push group parsed))
              (when parsed
                (setf pairs (append pairs (list (cons event (nreverse parsed)))))))))))
    (make-parsed-codex-config
     :config (make-codex-hook-config :pairs pairs)
     :skipped (nreverse (car skipped)))))

(defun codex-hooks-for-event (config event)
  "CONFIG's matcher groups for EVENT, in config order."
  (cdr (assoc event (codex-hook-config-pairs config) :test #'equal)))
