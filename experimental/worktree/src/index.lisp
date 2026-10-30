;;;; index.lisp --- Git worktree creation facts
;;;;
;;;; Port of `packages/experimental/worktree/src/index.ts' minus the process and
;;;; filesystem providers: the validated configuration, the branch/revision a
;;;; request resolves to, the Git argv every step runs, and the clean/smudge/filter
;;;; overrides a checkout disables without touching Git config.
;;;;
;;;; Differences from the original:
;;;;   The service is not constructed
;;;;     `WorktreeService' injects the working-directory, filesystem, subprocess, and
;;;;     sandbox services; this port has the first, not the rest.  What is here is
;;;;     everything a creation needs decided: validation, resolution, argv, and the
;;;;     filter-driver overrides.
;;;;   The argv is data
;;;;     `GIT-INVOCATION' answers the executable and literal arguments (the two `-c'
;;;;     settings included), so a caller with a process surface runs it and feeds the
;;;;     captured text back.

(in-package #:eikonal.harness.experimental.worktree)

(defparameter +default-worktree-directory+ ".agents/worktrees"
  "Relative checkout pool inside the source repository.")

(defparameter +default-name-prefix+ "dsh-"
  "Prefix for automatically generated branch and checkout names.

0.2.1-rc.3 shortened the generated name and moved the prefix: a name now leads
back to the Session that created it.")

(defparameter +default-timeout-ms+ 60000
  "Deadline for one command, in milliseconds.")

(defparameter +default-grace-ms+ 3000
  "Termination grace period for each managed subprocess, in milliseconds.")

(defparameter +default-max-output-bytes+ 65536
  "Maximum captured bytes per output stream.")

(defparameter +max-timer-delay-ms+ (* 24 60 60 1000)
  "The largest delay a timer may be asked for, matching the timeout package's cap.")

(defparameter +git-selector-variables+
  '("GIT_DIR" "GIT_WORK_TREE" "GIT_COMMON_DIR" "GIT_INDEX_FILE" "GIT_OBJECT_DIRECTORY"
    "GIT_ALTERNATE_OBJECT_DIRECTORIES" "GIT_CONFIG" "GIT_CONFIG_PARAMETERS"
    "GIT_CONFIG_COUNT" "GIT_CEILING_DIRECTORIES" "GIT_PREFIX" "GIT_SHALLOW_FILE"
    "GIT_GRAFT_FILE" "GIT_REPLACE_REF_BASE" "GIT_ATTR_SOURCE")
  "Inherited selectors a Git subprocess must not see, cleared before it runs.")

(defstruct (worktree-config (:constructor make-worktree-config
                               (&key (directory +default-worktree-directory+)
                                     (name-prefix +default-name-prefix+)
                                     (git-command "git") (node-command "node")
                                     (timeout-ms +default-timeout-ms+)
                                     (grace-ms +default-grace-ms+)
                                     (max-output-bytes +default-max-output-bytes+))))
  "Resolved worktree location, generated names, executables, and subprocess limits."
  (directory +default-worktree-directory+ :read-only t)
  (name-prefix +default-name-prefix+ :read-only t)
  (git-command "git" :read-only t)
  (node-command "node" :read-only t)
  (timeout-ms +default-timeout-ms+ :read-only t)
  (grace-ms +default-grace-ms+ :read-only t)
  (max-output-bytes +default-max-output-bytes+ :read-only t))

(define-condition worktree-error (error)
  ((message :initarg :message :reader worktree-error-message))
  (:report (lambda (condition stream)
             (write-string (worktree-error-message condition) stream))))

(defun %positive-limit-p (value)
  (and (integerp value) (plusp value) (<= value +max-timer-delay-ms+)))

(defun relative-path-p (value)
  "Whether VALUE is a relative path without a backslash, colon, or dot segment.

Rejected independently of Git's own branch-name grammar, as the original does."
  (and (stringp value)
       (plusp (length value))
       (not (find #\\ value))
       (not (find #\: value))
       (every (lambda (part)
                (and (plusp (length part))
                     (not (equal part "."))
                     (not (equal part ".."))))
              (uiop:split-string value :separator "/"))))

(defun resolve-worktree-config (config)
  "Validate CONFIG and answer its resolved form.

CONFIG is a plist; omitted members take the documented defaults.  Signals
WORKTREE-ERROR for a directory that is not a relative pool, a name prefix that
would not produce a relative branch, an empty executable, or a limit outside the
timer range."
  (let* ((directory (or (getf config :directory) +default-worktree-directory+))
         (prefix (or (getf config :name-prefix) +default-name-prefix+))
         (git (or (getf config :git-command) "git"))
         (node (or (getf config :node-command) "node"))
         (timeout (or (getf config :timeout-ms) +default-timeout-ms+))
         (grace (or (getf config :grace-ms) +default-grace-ms+))
         (max-output (or (getf config :max-output-bytes) +default-max-output-bytes+)))
    (unless (relative-path-p directory)
      (error 'worktree-error
             :message "worktree: directory must be a relative directory without dot segments"))
    (unless (and (relative-path-p (concatenate 'string prefix "name"))
                 (not (and (plusp (length prefix)) (char= (char prefix 0) #\-))))
      (error 'worktree-error
             :message "worktree: namePrefix must produce a relative branch name"))
    (dolist (pair (list (cons "gitCommand" git) (cons "nodeCommand" node)))
      (unless (and (stringp (cdr pair))
                   (plusp (length (string-trim '(#\Space #\Tab) (cdr pair)))))
        (error 'worktree-error
               :message (format nil "worktree: ~a must not be empty" (car pair)))))
    (dolist (pair (list (cons "timeoutMs" timeout) (cons "graceMs" grace)
                        (cons "maxOutputBytes" max-output)))
      (unless (%positive-limit-p (cdr pair))
        (error 'worktree-error
               :message (format nil "worktree: ~a must be a positive integer no greater than ~a"
                                (car pair) +max-timer-delay-ms+))))
    (make-worktree-config :directory directory :name-prefix prefix
                          :git-command git :node-command node
                          :timeout-ms timeout :grace-ms grace
                          :max-output-bytes max-output)))

(defstruct (worktree-spec (:constructor make-worktree-spec (&key branch revision)))
  "The branch and revision one creation resolves to."
  (branch nil :read-only t)
  (revision nil :read-only t))

(defun %first-uuid (session-id)
  "The first UUID SESSION-ID spells, lowercase, or NIL when it spells none.

The original matches with a regular expression; this port has no pattern engine in
this system, so the 8-4-4-4-12 shape is checked position by position."
  (when (stringp session-id)
    (loop for start from 0 below (max 0 (- (length session-id) 35))
          for candidate = (subseq session-id start (+ start 36))
          when (and (char= (char candidate 8) #\-)
                    (char= (char candidate 13) #\-)
                    (char= (char candidate 18) #\-)
                    (char= (char candidate 23) #\-)
                    (loop for index from 0 below 36
                          always (or (member index '(8 13 18 23))
                                     (digit-char-p (char candidate index) 16))))
          return (string-downcase candidate))))

(defun generated-worktree-name (prefix session-id)
  "Generate a branch and checkout name from PREFIX and SESSION-ID.

The prefix, the first eight hexadecimal digits of the first UUID in SESSION-ID, a
hyphen, and four random hexadecimal digits.  A Session id without a UUID gets
eight random hexadecimal digits after the prefix instead.  The name is unique only
with high probability, so creation still rejects an existing branch."
  (let ((uuid (%first-uuid session-id)))
    (if uuid
        (format nil "~a~a-~a" prefix (subseq uuid 0 8)
                (octets-to-hex (random-octets 2)))
        (format nil "~a~a" prefix (octets-to-hex (random-octets 4))))))

(defun resolve-worktree-spec (config request &key session-id)
  "The branch and revision REQUEST asks for, or the generated defaults.

A name must be a relative branch name that does not begin with a dash; a stated
revision must be non-empty.  An omitted name is generated from CONFIG's prefix and
SESSION-ID, so the name leads back to the Session the worktree is created for."
  (let* ((name (getf request :name))
         (branch (or name (generated-worktree-name
                           (worktree-config-name-prefix config) session-id))))
    (unless (and (relative-path-p branch)
                 (not (and (plusp (length branch)) (char= (char branch 0) #\-))))
      (error 'worktree-error
             :message "worktree name must be a relative Git branch name"))
    (let ((revision (or (getf request :from) "HEAD")))
      (when (zerop (length revision))
        (error 'worktree-error
               :message "worktree from must name a local commit, branch, or tag"))
      (make-worktree-spec :branch branch :revision revision))))

(defun git-invocation (config arguments &key work-tree)
  "The argv that runs the configured Git with ARGUMENTS.

The two `-c' settings disable repository hooks and the filesystem monitor for every
step, and WORK-TREE, when stated, selects the checkout the command addresses."
  (append (list (worktree-config-git-command config)
                "-c" "core.hooksPath=/dev/null"
                "-c" "core.fsmonitor=false")
          (when work-tree (list "--work-tree" work-tree))
          arguments))

(defun git-filter-drivers (stdout)
  "The filter driver names a `config --null --name-only --get-regexp ^filter.' listed.

STDOUT is the NUL-separated key list; a key counts only when its last segment is
one of the four filter attributes."
  (let ((drivers '()))
    (loop for key in (uiop:split-string stdout :separator (string #\Null))
          when (plusp (length key))
            do (let ((separator (position #\. key :from-end t)))
                 (when (and separator (> separator (length "filter."))
                            (member (subseq key (1+ separator)) '("clean" "smudge" "process" "required")
                                    :test #'equal))
                   (pushnew (subseq key (length "filter.") separator) drivers :test #'equal))))
    (nreverse drivers)))

(defun filter-driver-overrides (drivers)
  "The Git config environment that clears every filter attribute of DRIVERS.

Each driver contributes four `GIT_CONFIG_KEY_/VALUE_' pairs; `required' is set to
false and the other three to the empty string, which leaves Git's own config
untouched."
  (let ((pairs '())
        (index 0))
    (dolist (driver drivers)
      (dolist (attribute '("clean" "smudge" "process" "required"))
        (push (cons (format nil "GIT_CONFIG_KEY_~a" index)
                    (format nil "filter.~a.~a" driver attribute))
              pairs)
        (push (cons (format nil "GIT_CONFIG_VALUE_~a" index)
                    (if (equal attribute "required") "false" ""))
              pairs)
        (incf index)))
    (append (list "GIT_CONFIG_COUNT" (princ-to-string (* 4 (length drivers))))
            (loop for (key . value) in (nreverse pairs)
                  append (list key value)))))
