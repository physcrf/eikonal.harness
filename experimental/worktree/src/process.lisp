;;;; process.lisp --- Git command construction for the worktree service
;;;;
;;;; Port of the pure half of `packages/experimental/worktree/src/process.ts':
;;;; the environment Git runs with, the argv the service builds, the filter
;;;; overrides that disable configured clean/smudge/process drivers for the new
;;;; checkout, and the failure wording.  Spawning the command through the
;;;; subprocess and sandbox seams is not ported yet (see the asd).
;;;;
;;;; Differences from the original:
;;;;
;;;;   The environment is an alist of tombstones and values
;;;;     `GIT_ENV' is an object whose every member is `undefined' — a tombstone
;;;;     that removes an inherited entry.  This port spells that `(NAME . NIL)'.
;;;;   Filter overrides are built from the configured keys
;;;;     `git config --null --name-only --get-regexp ^filter\.' answers
;;;;     NUL-separated keys; the drivers are the names whose last segment is
;;;;     clean/smudge/process/required, and each driver contributes four
;;;;     `GIT_CONFIG_KEY_n'/`GIT_CONFIG_VALUE_n' pairs.

(in-package #:eikonal.harness.experimental.worktree)

(defparameter +git-environment-clears+
  '("GIT_DIR" "GIT_WORK_TREE" "GIT_COMMON_DIR" "GIT_INDEX_FILE"
    "GIT_OBJECT_DIRECTORY" "GIT_ALTERNATE_OBJECT_DIRECTORIES" "GIT_CONFIG"
    "GIT_CONFIG_PARAMETERS" "GIT_CONFIG_COUNT" "GIT_CEILING_DIRECTORIES"
    "GIT_PREFIX" "GIT_SHALLOW_FILE" "GIT_GRAFT_FILE" "GIT_REPLACE_REF_BASE"
    "GIT_ATTR_SOURCE")
  "Inherited entries a worktree command must not see.

Clearing them keeps an inherited repository, attribute tree, command-line
configuration, or replacement-ref selector from redirecting the command."
  )

(defparameter +git-command-environment+
  '(("GIT_TERMINAL_PROMPT" . "0")
    ("GIT_LFS_SKIP_SMUDGE" . "1")
    ("GIT_NO_LAZY_FETCH" . "1"))
  "The fixed entries every worktree command adds: no prompt, no LFS smudge, no lazy fetch.")

(defparameter +filter-attributes+
  '("clean" "smudge" "process" "required")
  "The per-driver attributes the checkout disables without changing Git config.")

(defun worktree-command-environment (&optional overrides)
  "The complete environment for one Git command.

Answers an alist: every `+GIT-ENVIRONMENT-CLEARS+' entry as a tombstone, then the
fixed entries, then OVERRIDES — so a caller's value wins over the fixed one, which
is upstream's spread order."
  (let ((base (append (mapcar (lambda (name) (cons name nil))
                              +git-environment-clears+)
                      +git-command-environment+)))
    ;; A caller's override replaces the entry, which is what an object spread
    ;; does; an alist would otherwise keep both and ASSOC would find the fixed one.
    (append (remove-if (lambda (entry)
                         (assoc (car entry) overrides :test #'equal))
                       base)
            overrides)))

(defparameter +git-safety-arguments+
  '("-c" "core.hooksPath=/dev/null" "-c" "core.fsmonitor=false")
  "Arguments placed before the subcommand so repository hooks and the fsmonitor
daemon cannot run inside a worktree operation.")

(defun worktree-command-argv (git-command arguments)
  "The argv for one Git command: the executable, the safety arguments, then ARGUMENTS.

Answers a vector of strings."
  (coerce (append (list git-command) +git-safety-arguments+ arguments) 'vector))

;;; ---------------------------------------------------------------------------
;;; Filter overrides
;;; ---------------------------------------------------------------------------

(defun %split-nul (text)
  "TEXT's NUL-separated fields, without a trailing empty one."
  (let ((fields (uiop:split-string text :separator (string (code-char 0)))))
    (if (and fields (equal (car (last fields)) ""))
        (butlast fields)
        fields)))

(defun git-filter-drivers (configured-keys)
  "The Git filter driver names CONFIGURED-KEYS names.

CONFIGURED-KEYS is the NUL-separated output of
`git config --null --name-only --get-regexp ^filter\.'.  A key counts when its
last segment is one of `+FILTER-ATTRIBUTES+', and the driver is the text between
`filter.' and that segment."
  (let ((drivers '()))
    (dolist (key (%split-nul (or configured-keys "")))
      (let ((dot (position #\. key :from-end t)))
        (when (and dot (> dot (length "filter.")))
          (let ((attribute (subseq key (1+ dot)))
                (driver (subseq key (length "filter.") dot)))
            (when (member attribute +filter-attributes+ :test #'equal)
              (pushnew driver drivers :test #'equal))))))
    (nreverse drivers)))

(defun git-filter-overrides (drivers)
  "The environment overrides that disable every filter DRIVER for one checkout.

Each driver contributes four pairs — clean/smudge/process set to the empty string
and `required' to `false' — and `GIT_CONFIG_COUNT' states how many pairs follow,
which is how Git takes configuration from the environment without writing it."
  (let ((pairs '())
        (index 0))
    (dolist (driver drivers)
      (dolist (attribute +filter-attributes+)
        (push (cons (format nil "GIT_CONFIG_KEY_~d" index)
                    (format nil "filter.~a.~a" driver attribute))
              pairs)
        (push (cons (format nil "GIT_CONFIG_VALUE_~d" index)
                    (if (equal attribute "required") "false" ""))
              pairs)
        (incf index)))
    (cons (cons "GIT_CONFIG_COUNT" (princ-to-string (* (length drivers) 4)))
          (nreverse pairs))))

;;; ---------------------------------------------------------------------------
;;; Failure wording
;;; ---------------------------------------------------------------------------

(defun worktree-command-failure (outcome stderr)
  "The refusal for a command that exited unexpectedly.

OUTCOME is the subprocess outcome plist: a signal name renders when the process
died by signal, the exit code otherwise."
  (let ((signal (getf outcome :signal))
        (exit-code (getf outcome :exit-code)))
    (format nil "worktree command failed (~a): ~a"
            (or signal exit-code)
            (string-trim '(#\Space #\Tab #\Newline #\Return) (or stderr "")))))

(defun worktree-timeout-failure (errno)
  "The refusal when a command outlived the service's deadline."
  (format nil "worktree command timed out (~a)" errno))
