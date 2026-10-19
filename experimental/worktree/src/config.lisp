;;;; config.lisp --- worktree configuration and request resolution
;;;;
;;;; Port of the configuration and request-resolution half of
;;;; `packages/experimental/worktree/src/index.ts'.
;;;;
;;;; The service itself — creating the branch and checkout through Git under the
;;;; calling Session's sandbox policy, and publishing the new working directory —
;;;; is not ported yet: it needs the subprocess, sandbox, filesystem, and
;;;; working-directory seams wired together, and the port's `git' invocation
;;;; surface is a separate piece of work (see log.md).  What is ported here is the
;;;; part that refuses a worktree before anything runs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The configuration is a structure
;;;;     `WorktreeConfig' holds the resolved defaults and accessors stand in for
;;;;     the original's `Required<Config>'.
;;;;   `MAX_TIMER_DELAY_MS' is a stated constant
;;;;     The port's timeout module has no maximum delay (its own note says so), so
;;;;     the bound exists only to keep a configuration portable between runtimes.
;;;;     `+MAX-TIMER-DELAY-MS+' carries Node's value and the refusal message names
;;;;     it, exactly as the original does.
;;;;   A generated name uses the port's UUID
;;;;     `randomUUID()' is EIKONAL.HARNESS.UTIL.CRYPTO:RANDOM-UUID; the shape is the same
;;;;     hyphenated UUIDv4 text.

(in-package #:eikonal.harness.experimental.worktree)

(defparameter +max-timer-delay-ms+ 2147483647
  "The largest delay the reference runtime's timers accept (2^31 − 1 ms).

Kept as a configuration bound so a worktree configuration stays portable between
runtimes; the port's own timeout module has no maximum.")

(defstruct (worktree-config
            (:constructor make-worktree-config
                (&key (directory ".agents/worktrees")
                      (name-prefix "worktree-")
                      (git-command "git")
                      (node-command "node")
                      (timeout-ms 60000)
                      (grace-ms 3000)
                      (max-output-bytes 65536))))
  "Resolved worktree configuration: location, generated names, executables, and limits."
  (directory ".agents/worktrees" :read-only t)
  (name-prefix "worktree-" :read-only t)
  (git-command "git" :read-only t)
  (node-command "node" :read-only t)
  (timeout-ms 60000 :read-only t)
  (grace-ms 3000 :read-only t)
  (max-output-bytes 65536 :read-only t))

(defun relative-path-p (value)
  "Whether VALUE is a relative path without traversal, independently of Git's grammar.

A backslash or a colon is refused outright, and every slash-separated segment must
be non-empty and neither `.` nor `..'."
  (and (stringp value)
       (plusp (length value))
       (not (find #\\ value))
       (not (find #\: value))
       (every (lambda (part)
                (and (plusp (length part))
                     (not (equal part "."))
                     (not (equal part ".."))))
              (uiop:split-string value :separator "/"))))

(defun %percent-stringp (value)
  (and (stringp value) (plusp (length (string-trim '(#\Space #\Tab) value)))))

(defun %positive-bounded-p (value)
  (and (integerp value) (plusp value) (<= value +max-timer-delay-ms+)))

(defun resolve-worktree-config (config)
  "Validate CONFIG and answer its resolved form, or signal a refusal.

CONFIG is the plugin's raw plist; every member is optional and defaults to the
reference value.  The refusals are the original's own, one message each."
  (let ((resolved (make-worktree-config
                   :directory (or (getf config :directory) ".agents/worktrees")
                   :name-prefix (or (getf config :name-prefix) "worktree-")
                   :git-command (or (getf config :git-command) "git")
                   :node-command (or (getf config :node-command) "node")
                   :timeout-ms (or (getf config :timeout-ms) 60000)
                   :grace-ms (or (getf config :grace-ms) 3000)
                   :max-output-bytes (or (getf config :max-output-bytes) 65536))))
    (unless (relative-path-p (worktree-config-directory resolved))
      (error "worktree: directory must be a relative directory without dot segments"))
    (let ((prefix (worktree-config-name-prefix resolved)))
      (unless (and (relative-path-p (concatenate 'string prefix "name"))
                   (not (and (plusp (length prefix)) (char= (char prefix 0) #\-))))
        (error "worktree: namePrefix must produce a relative branch name")))
    (dolist (key '(:git-command :node-command))
      (let ((value (if (eq key :git-command)
                       (worktree-config-git-command resolved)
                       (worktree-config-node-command resolved))))
        (unless (%percent-stringp value)
          (error "worktree: ~(~a~) must not be empty"
                 (if (eq key :git-command) "gitCommand" "nodeCommand")))))
    (dolist (key '(:timeout-ms :grace-ms :max-output-bytes))
      (let ((value (ecase key
                     (:timeout-ms (worktree-config-timeout-ms resolved))
                     (:grace-ms (worktree-config-grace-ms resolved))
                     (:max-output-bytes (worktree-config-max-output-bytes resolved)))))
        (unless (%positive-bounded-p value)
          (error "worktree: ~(~a~) must be a positive integer no greater than ~a"
                 (ecase key
                   (:timeout-ms "timeoutMs")
                   (:grace-ms "graceMs")
                   (:max-output-bytes "maxOutputBytes"))
                 +max-timer-delay-ms+))))
    resolved))

(defun resolve-worktree-request (config request)
  "Resolve a create request into `(:BRANCH … :REVISION …)'.

REQUEST is a plist with optional `:NAME' (new branch, also the relative checkout
directory) and `:FROM' (local revision).  An omitted name is generated from the
configuration's prefix; an omitted revision selects HEAD."
  (let* ((name (getf request :name))
         (branch (or name
                     (concatenate 'string (worktree-config-name-prefix config)
                                  (random-uuid)))))
    (unless (and (relative-path-p branch)
                 (not (char= (char branch 0) #\-)))
      (error "worktree name must be a relative Git branch name"))
    (let ((revision (or (getf request :from) "HEAD")))
      (when (zerop (length revision))
        (error "worktree from must name a local commit, branch, or tag"))
      (list :branch branch :revision revision))))
