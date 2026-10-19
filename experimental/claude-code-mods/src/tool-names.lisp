;;;; tool-names.lisp --- Claude Code tool-name aliases
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/tool-names.ts'.
;;;;
;;;; A mod's matchers and `e.tool' use Claude Code's built-in tool names; the
;;;; registry knows the harness names.  The table translates both ways, with
;;;; deployment overrides extending or replacing an entry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The table is an alist of `(MOD-NAME . HARNESS-NAME)' pairs
;;;;     `DEFAULT_TOOL_ALIASES' is a frozen object; a Lisp alist carries the same
;;;;     shape and keeps the reference order, which a hash table would lose.
;;;;   The translation is a structure of two tables
;;;;     `ToolNameAliases' is two closures over maps in the original; two hash
;;;;     tables with readers make the direction explicit here.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +default-tool-aliases+
  '(("Bash" . "bash")
    ("Read" . "read")
    ("Edit" . "edit")
    ("Write" . "write")
    ("Glob" . "glob")
    ("Grep" . "grep")
    ("WebFetch" . "web_fetch")
    ("WebSearch" . "web_search")
    ("Task" . "subagent")
    ("TodoWrite" . "todo_write")
    ("AskUserQuestion" . "ask_user_question")
    ("ExitPlanMode" . "exit_plan_mode")
    ("Skill" . "skill"))
  "Claude Code tool name → harness tool name, for the built-in tools both ship.")

(defstruct (tool-aliases
            (:constructor %make-tool-aliases (forward reverse)))
  "Two-way tool-name translation: FORWARD is mod → harness, REVERSE harness → mod."
  (forward nil :read-only t)
  (reverse nil :read-only t))

(defun create-tool-name-aliases (&optional overrides)
  "Build the translation from the built-in table plus deployment OVERRIDES.

OVERRIDES is an alist of `(MOD-NAME . HARNESS-NAME)' entries that extend or
replace the defaults."
  (let ((forward (make-hash-table :test #'equal))
        (reverse (make-hash-table :test #'equal)))
    (dolist (entry +default-tool-aliases+)
      (setf (gethash (car entry) forward) (cdr entry)))
    (dolist (entry overrides)
      (setf (gethash (car entry) forward) (cdr entry)))
    (maphash (lambda (mod-name harness-name)
               ;; A later alias for the same harness name wins the reverse
               ;; direction, which is a spread object's last-write semantics.
               (setf (gethash harness-name reverse) mod-name))
             forward)
    (%make-tool-aliases forward reverse)))

(defun tool-alias-to-mod (aliases harness-name)
  "The name a mod sees for HARNESS-NAME: its alias, or the harness name itself."
  (gethash harness-name (tool-aliases-reverse aliases) harness-name))

(defun tool-alias-to-harness (aliases mod-name)
  "The harness tool a mod named: the alias target, or the name itself."
  (gethash mod-name (tool-aliases-forward aliases) mod-name))
