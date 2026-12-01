;;;; shell-activity.lisp --- the shell's own account of whether it is at a prompt
;;;;
;;;; Port of `subprocess/subprocess-local/src/shell-activity.ts'.  One ordinary
;;;; interactive shell is asked to report its own lifecycle transitions into a
;;;; private file: its prompt hook writes `shell-pid:sequence:idle' and the hook
;;;; that runs just before a command's output writes `shell-pid:sequence:busy'.
;;;; Nothing else can authorize "this shell is idle" — a quiet terminal is not
;;;; evidence, and an arbitrary program's output is not either.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The templates are lines, not one format string
;;;;     `writeFileSync(rc, [...].join('\n'))' is an array of lines and stays one
;;;;     here.  A Common Lisp format string would have to escape every literal
;;;;     tilde in `~/.bashrc' and in the shell's own `=~' operator, and the
;;;;     resulting text is shell source rather than a message; only the lines that
;;;;     interpolate a path are formatted.
;;;;   The temporary directory is made by hand
;;;;     `mkdtempSync' has no sb-posix counterpart, so a random name is tried with
;;;;     `mkdir' at mode 0700 and a collision is retried.  The mode matters: the
;;;;     state file records the shell's pid and sequence, which is nobody else's
;;;;     business.
;;;;   A write is a whole-file write
;;;;     Both templates are written once, at preparation, with `:if-exists
;;;;     :supersede' after the exclusive directory was created; there is no
;;;;     `flag: "wx"' to honour.
;;;;   The environment is an alist
;;;;     `{ ...env, ZDOTDIR: directory }' is the port's alist convention: the
;;;;     Zsh launch appends its entry, and nothing else about the environment is
;;;;     rewritten here.  See CHILD-ENV for the layers below this one.

(in-package #:eikonal.harness.subprocess.subprocess-local)

(alexandria:define-constant +shell-activity-directory-prefix+ "dsh-shell-"
  :test #'equalp
  :documentation "The name prefix of one shell's private integration directory.

The original asks the platform for `dsh-shell-XXXXXX'; the random part is this
port's own, so the prefix is the only fixed part.")

(alexandria:define-constant +shell-activity-state-file+ "state"
  :test #'equalp
  :documentation "The file the shell's hooks write and this side reads.")

(alexandria:define-constant +shell-activity-guards-file+ "guards"
  :test #'equalp
  :documentation "The file the Bash prompt hook dumps `trap -p' into.

It is what distinguishes an ordinary prompt from one where the user's own
environment installed a trap: a shell with traps has an untrustworthy prompt
timestamp, so the hook reports `unknown' rather than `idle'.")

(alexandria:define-constant +shell-activity-bash-rc-file+ "bashrc"
  :test #'equalp
  :documentation "The `--rcfile' the Bash launch reads instead of `~/.bashrc'.")

(alexandria:define-constant +shell-activity-zsh-env-file+ ".zshenv"
  :test #'equalp
  :documentation "The `ZDOTDIR' file the Zsh launch reads before anything else.")

;;; ---------------------------------------------------------------------------
;;; One shell's private integration
;;; ---------------------------------------------------------------------------

(defclass shell-activity ()
  ((directory :initarg :directory :reader shell-activity-directory)
   (argv :initarg :argv :reader shell-activity-argv)
   (env :initarg :env :reader shell-activity-env)
   (revision :initform 0 :accessor %activity-revision)
   (observed :initform "" :accessor %activity-observed)
   (invalidated :initform nil :accessor %activity-invalidated)
   (state :initform :unknown :accessor %activity-state))
  (:documentation
   "One interactive shell's opt-in lifecycle reporting.

ARGV and ENV are what the launch must use instead of the spec's own — the Bash
integration replaces the shell's rc file and the Zsh one adds ZDOTDIR.  REVISION
counts every change in what the shell reported, so a consumer can tell a fresh
observation from a repeated one."))

(defun shell-activity-invalidate (activity)
  "Forget the shell's prompt evidence before input or a signal is delivered.

The sequence the shell reports is only meaningful while nothing has been written
since it reported: input that has not produced output yet would otherwise be read
as a shell that is still sitting at its prompt."
  (setf (%activity-invalidated activity) (shell-activity-read activity)
        (%activity-state activity) :unknown)
  (incf (%activity-revision activity))
  nil)

(defun shell-activity-inspect (activity pid)
  "The shell's lifecycle evidence, as `(:STATE KEYWORD :REVISION N)'.

PID is the shell the integration was prepared for; a state file naming another pid
belongs to a subshell or to a reuse of the directory, and is not evidence about this
shell."
  (let* ((record (shell-activity-read activity))
         (fields (%activity-fields record)))
    (when (string/= record (%activity-observed activity))
      (setf (%activity-observed activity) record)
      (incf (%activity-revision activity)))
    (setf (%activity-state activity)
          (cond ((equal record (%activity-invalidated activity)) :unknown)
                ((null fields) :unknown)
                ((string/= (first fields) (princ-to-string pid)) :unknown)
                ((equal (third fields) "idle") :idle)
                ((equal (third fields) "busy") :busy)
                (t :unknown)))
    (list :state (%activity-state activity) :revision (%activity-revision activity))))

(defun shell-activity-dispose (activity)
  "Remove the private directory once the shell it belongs to is quiescent."
  (uiop:delete-directory-tree (shell-activity-directory activity)
                              :validate t :if-does-not-exist :ignore)
  nil)

(defun shell-activity-read (activity)
  "The state file's current contents, or the empty string when it is not there."
  (handler-case
      (uiop:read-file-string (merge-pathnames +shell-activity-state-file+
                                              (shell-activity-directory activity)))
    (error () "")))

(defun %activity-fields (record)
  "RECORD split into `(PID SEQUENCE STATE)', or NIL when it is not one.

The original matches `/^(\\d+):(\\d+):(idle|busy)\\n?$/u' in one step; a record that
does not have exactly three colon-separated fields, whose first two are decimal, is
not that line, and a state outside the vocabulary is not evidence either."
  (let* ((trimmed (string-right-trim '(#\Newline #\Return #\Space) record))
         (fields (uiop:split-string trimmed :separator ":")))
    (when (and (= (length fields) 3)
               (every (lambda (field)
                        (and (plusp (length field)) (every #'digit-char-p field)))
                      (list (first fields) (second fields))))
      fields)))

;;; ---------------------------------------------------------------------------
;;; Preparing one launch
;;; ---------------------------------------------------------------------------

(defun %shell-quote (value)
  "VALUE as a single-quoted shell word, which is the original's `quote'."
  (with-output-to-string (out)
    (write-char #\' out)
    (loop for char across value
          do (if (char= char #\')
                 (write-string "'\\''" out)
                 (write-char char out)))
    (write-char #\' out)))

(defun %shell-activity-directory ()
  "A fresh private directory for one shell's integration files.

`mkdtempSync' has no sb-posix counterpart, so a random name is made with `mkdir' at
mode 0700 and a collision is retried; the mode is asked for at creation rather than
corrected afterwards, so the directory is never briefly readable."
  (let ((root (uiop:temporary-directory)))
    (loop repeat 32
          for name = (format nil "~a~36r" +shell-activity-directory-prefix+
                             (random (expt 36 8)))
          for path = (merge-pathnames (format nil "~a/" name) root)
          do (handler-case
                 (progn (sb-posix:mkdir (namestring path) #o700)
                        (return path))
               (sb-posix:syscall-error () nil))
          finally (error 'shell-activity-directory-error))))

(defun %write-shell-lines (path lines)
  "Write LINES to PATH, one per line, replacing anything already there."
  (with-open-file (out path :direction :output :if-exists :supersede
                            :if-does-not-exist :create
                            :external-format :utf-8)
    (dolist (line lines)
      (write-string line out)
      (write-char #\Newline out)))
  path)

(defun %bash-rc-lines (state guards)
  "The rc file that gives one Bash shell its lifecycle hooks.

The version fence and the readonly-declaration fence are the original's: the
`PS0'/`PROMPT_COMMAND' integration needs Bash 4.4, and a shell whose own startup
files made either variable readonly cannot be hooked at all."
  (list "[[ ! -r ~/.bashrc ]] || builtin source ~/.bashrc"
        "if (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )) && [[ ! $(declare -p PROMPT_COMMAND PS0 2>/dev/null) =~ declare\\ -[^[:space:]]*r ]]; then"
        "  __dsh_shell_pid=$BASHPID; __dsh_shell_sequence=0"
        "  __dsh_shell_idle() {"
        "    local result=$?"
        "    if [[ $BASHPID == \"$__dsh_shell_pid\" ]]; then"
        "      (( ++__dsh_shell_sequence ))"
        "      local activity=idle"
        (format nil "      builtin trap -p >| ~a" guards)
        (format nil "      [[ ! -s ~a ]] || activity=unknown" guards)
        (format nil "      builtin printf '%s:%s:%s\\n' \"$BASHPID\" \"$__dsh_shell_sequence\" \"$activity\" >| ~a"
                state)
        "    fi"
        "    return \"$result\""
        "  }"
        "  if [[ $(declare -p PROMPT_COMMAND 2>/dev/null) == \"declare -a \"* ]]; then"
        "    PROMPT_COMMAND+=(__dsh_shell_idle)"
        "  else"
        "    PROMPT_COMMAND=\"${PROMPT_COMMAND}\"$'\\n'\"__dsh_shell_idle\""
        "  fi"
        ;; Single-quoted, as the original's `quote()' makes it: PS0 must hold the
        ;; command substitution as text so the shell runs it each time it reads a
        ;; command.  Unquoted, the substitution runs once while the rc file is
        ;; sourced, PS0 becomes the empty string, and the busy edge never fires.
        (format nil "  PS0+=~a"
                (%shell-quote
                 (format nil "$(builtin printf '%s:%s:busy' \"$__dsh_shell_pid\" \"$__dsh_shell_sequence\" >| ~a)"
                         state)))
        "fi"))

(defun %zsh-env-lines (state guards zsh-dot-dir)
  "The `.zshenv' that gives one Zsh shell its lifecycle hooks.

`add-zle-hook-widget' reports the line editor entering and leaving a prompt, and
`precmd' reports a command having run, which together give the same two edges the
Bash hooks do.  ZSH-DOT-DIR is the value the launch environment already carried, and
undefined means the shell's own `ZDOTDIR' must not survive into this file."
  (list (if zsh-dot-dir
            (format nil "ZDOTDIR=~a" (%shell-quote zsh-dot-dir))
            "unset ZDOTDIR")
        "[[ ! -r ${ZDOTDIR:-$HOME}/.zshenv ]] || builtin source \"${ZDOTDIR:-$HOME}/.zshenv\""
        "typeset -g __dsh_shell_pid=$$ __dsh_shell_sequence=0"
        "__dsh_shell_activity() {"
        "  (( ZSH_SUBSHELL == 0 && $$ == __dsh_shell_pid )) || return"
        "  (( ++__dsh_shell_sequence ))"
        (format nil "  builtin printf '%s:%s:%s\\n' \"$$\" \"$__dsh_shell_sequence\" \"$1\" >| ~a" state)
        "  return 0"
        "}"
        "__dsh_shell_idle() {"
        ;; A single pair of braces: the original writes `{ builtin trap; zle -F; }',
        ;; and the port's FORMAT has no use for `{', so a doubled brace would land
        ;; in the file verbatim and make `.zshenv' invalid.
        (format nil "  { builtin trap; zle -F; } >| ~a" guards)
        "  if [[ $CONTEXT != start || -n $BUFFER ]]; then __dsh_shell_activity busy"
        (format nil "  elif [[ -s ~a || -n ${(k)functions[(I)TRAP*]} ]]; then __dsh_shell_activity unknown"
                guards)
        "  else __dsh_shell_activity idle; fi"
        "}"
        "__dsh_shell_busy() { __dsh_shell_activity busy }"
        "__dsh_shell_init() {"
        "  autoload -Uz add-zle-hook-widget add-zsh-hook"
        "  add-zle-hook-widget line-init __dsh_shell_idle"
        "  add-zle-hook-widget line-finish __dsh_shell_busy"
        "  add-zsh-hook preexec __dsh_shell_busy"
        "  precmd_functions=(${precmd_functions:#__dsh_shell_init})"
        "}"
        "typeset -ga precmd_functions"
        "precmd_functions+=(__dsh_shell_init)"))

(defun %shell-basename (path)
  "PATH's last component, which is how the original selects an integration."
  (let ((slash (position #\/ path :from-end t)))
    (if slash (subseq path (1+ slash)) path)))

(defun prepare-shell-activity (spec env)
  "Prepare one shell's lifecycle integration, or answer NIL when it is not asked for.

SPEC is a terminal spawn spec and ENV is the scrubbed environment the launch will
use.  The original also takes the platform and refuses Windows; this port has one
platform, so only the launch shape is checked here: a request that asked for the
integration, an argv that is exactly `<shell> -i', and a shell whose integration is
known."
  (let ((argv (spawn-terminal-spec-argv spec)))
    (unless (and (eql (spawn-terminal-spec-shell-activity spec) t)
                 (= (length argv) 2)
                 (equal (aref argv 1) "-i"))
      (return-from prepare-shell-activity nil))
    (let ((shell (%shell-basename (aref argv 0))))
      (unless (member shell '("bash" "zsh") :test #'equal)
        (return-from prepare-shell-activity nil))
      (let ((directory (%shell-activity-directory)))
        (handler-case
            (let* ((state (%shell-quote (namestring
                                         (merge-pathnames +shell-activity-state-file+
                                                          directory))))
                   (guards (%shell-quote (namestring
                                          (merge-pathnames +shell-activity-guards-file+
                                                           directory)))))
              (if (equal shell "bash")
                  (progn
                    (%write-shell-lines (merge-pathnames +shell-activity-bash-rc-file+
                                                         directory)
                                        (%bash-rc-lines state guards))
                    (make-instance 'shell-activity
                                   :directory directory
                                   :argv (list (aref argv 0)
                                               "--rcfile"
                                               (namestring
                                                (merge-pathnames
                                                 +shell-activity-bash-rc-file+
                                                 directory))
                                               "-i")
                                   :env env))
                  (progn
                    (%write-shell-lines (merge-pathnames
                                         +shell-activity-zsh-env-file+ directory)
                                        (%zsh-env-lines state guards
                                                        (%environment-value env
                                                                            "ZDOTDIR")))
                    (make-instance 'shell-activity
                                   :directory directory
                                   :argv argv
                                   :env (append env
                                                (list (cons "ZDOTDIR"
                                                            (namestring directory))))))))
          (error (condition)
            (uiop:delete-directory-tree directory :validate t
                                                 :if-does-not-exist :ignore)
            (error condition)))))))
