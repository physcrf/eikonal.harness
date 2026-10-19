;;;; host-prompt.lisp --- `$.prompt.submit' and the `command.*' ops
;;;;
;;;; Port of the `prompt.submit', `command.run', and `command.list' ops of
;;;; `createHostOps' in `packages/experimental/claude-code-mods/src/host-ops.ts'.
;;;; A mod can speak as the user, ask the command runtime to run a slash command,
;;;; and list what the command runtime serves.
;;;;
;;;; Differences from the original:
;;;;   The command runtime is an argument
;;;;     `ctx.get('commands')' is resolved once by the caller and passed here, as
;;;;     with the other host op tables.
;;;;   A command's source is the caller's set
;;;;     The original keeps the names its own mods registered in `modCommands';
;;;;     that set is an argument here, so this table answers `plugin' only for the
;;;;     names its composition registered.
;;;;   `prompt.submit' names the mod unless `asUser'
;;;;     The framing is the original's: `Message from the "<mod>" mod:\n<body>'
;;;;     unless the request says the text is the user's own.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +prompt-mod-framing+ "Message from the \"~a\" mod:~%~a"
  "How a mod's prompt is framed when it is not submitted as the user's own.")

(defun %prompt-require-agent (context op)
  (let ((agent (getf (getf context :binding) :agent)))
    (unless agent
      (error "$.~a needs a live agent, and this event has none" op))
    agent))

(defun host-prompt-ops (&key commands mod-commands)
  "The `prompt.submit' handler, as a function of the op name.

COMMANDS is accepted for the uniform arity of the op tables; submitting a prompt
needs none.  MOD-COMMANDS belongs to COMMAND-OPS."
  (declare (ignore commands mod-commands))
  (lambda (op)
    (when (equal op "prompt.submit")
      (lambda (input context)
        (let* ((agent (%prompt-require-agent context "prompt.submit"))
               (text (json-object-field input "text"))
               (as-user (eq (json-object-field input "asUser") t))
               (mod (getf context :mod))
               (framed (if as-user
                           (if (stringp text) text
                               (error "$.prompt.submit text must be a string"))
                           (format nil +prompt-mod-framing+
                                   (if mod (loaded-mod-name mod) "unknown")
                                   (if (stringp text) text
                                       (error "$.prompt.submit text must be a string")))))
               (message (eikonal.harness.llm.llm:create-user-message
                         (vector (list :type :text :text framed))
                         (list :kind :user))))
          (agent-followup agent message)
          (list "text" framed))))))

(defun %command-info (descriptor mod-commands)
  (let ((name (nth-value 0 (json-object-field descriptor "name"))))
    (list "name" name
          "description" (or (nth-value 0 (json-object-field descriptor "description")) "")
          "source" (if (gethash name mod-commands) "plugin" "builtin"))))

(defun host-command-ops (runtime &key (mod-commands (make-hash-table :test #'equal)))
  "The `command.list' and `command.run' handlers over RUNTIME.

MOD-COMMANDS holds the command names the composition's own mods registered, which
is what makes a listed command's source `plugin' rather than `builtin'."
  (flet ((list-handler (input context)
           (declare (ignore input))
           (let ((agent (%prompt-require-agent context "command.list")))
             (if (null runtime)
                 (vector)
                 (coerce (map 'list (lambda (descriptor)
                                     (%command-info descriptor mod-commands))
                              (command-runtime-list runtime agent))
                         'vector))))
         (run-handler (input context)
           (let* ((agent (%prompt-require-agent context "command.run"))
                  (command (json-object-field input "command"))
                  (args (json-object-field input "args")))
             (unless (and (stringp command) (plusp (length command)))
               (error "$.command.run command must be a non-empty string"))
             (let* ((line (if (and (stringp args) (plusp (length args)))
                              (format nil "/~a ~a" command args)
                              (format nil "/~a" command)))
                    (execution (command-runtime-execute runtime agent line (vector)
                                                       (getf context :signal))))
               (unless execution
                 (error "/~a is not a command" command))
               (let* ((result (getf execution :result))
                      (kind (nth-value 0 (json-object-field result "kind"))))
                 (when (equal kind "error")
                   (error "~a" (nth-value 0 (json-object-field result "text"))))
                 (list "text" (or (nth-value 0 (json-object-field result "text")) "")))))))
    (lambda (op)
      (cond
        ((equal op "command.list") #'list-handler)
        ((equal op "command.run") #'run-handler)
        (t nil)))))
