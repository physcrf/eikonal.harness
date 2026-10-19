;;;; checkout.lisp --- create a branch and checkout, then enter it
;;;;
;;;; Port of `WorktreeService#create' from
;;;; `packages/experimental/worktree/src/index.ts'.
;;;;
;;;; The flow is upstream's, step for step: ensure the caller's current directory,
;;;; validate the branch name, find the repository root and the pinned commit,
;;;; refuse an existing branch or checkout, allocate the pool directory, create the
;;;; checkout without filters, and publish it as the Session's directory.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Directory allocation is argv, not a Node child
;;;;     Upstream spawns `node --input-type=module -e PREPARE_DIRECTORY' so the
;;;;     allocation happens inside the process sandbox.  This port runs `mkdir -p'
;;;;     through the same confined command runner for the same reason, and detects
;;;;     a newly created pool with `lstat' before writing its self-ignoring
;;;;     `.gitignore' through the filesystem seam.
;;;;   The seams are passed explicitly
;;;;     `SERVICES' is a plist of `:SUBPROCESS', `:SANDBOX', `:FS', `:POLICY',
;;;;     `:ENSURE-DIRECTORY', and `:PUBLISH-DIRECTORY'.  The last two are functions
;;;;     of `(AGENT SIGNAL)' and `(AGENT PATH SIGNAL)', so this module does not
;;;;     decide where the working-directory service lives.
;;;;   Failures after allocation name the retained artifacts
;;;;     The original's catch adds "Any created checkout and branch are retained";
;;;;     the same message is built here, without a cause chain to render.

(in-package #:eikonal.harness.experimental.worktree)

(defun %trim-newline (text)
  (string-right-trim '(#\Newline #\Return) text))

(defun worktree-process-config (config)
  "CONFIG's resource limits as the command runner's own shape."
  (make-process-config :timeout-ms (worktree-config-timeout-ms config)
                       :grace-ms (worktree-config-grace-ms config)
                       :max-output-bytes (worktree-config-max-output-bytes config)))

(defun %git (services config cwd arguments &key signal (allowed-exit-codes '(0)) env)
  "Run one Git command in CWD and answer RUN-COMMAND's result."
  (run-command services (worktree-process-config config) (getf services :policy) cwd
               (worktree-command-argv (worktree-config-git-command config) arguments)
               :signal signal
               :allowed-exit-codes allowed-exit-codes
               :env env))

(defun %mkdir (services config cwd directory &key signal)
  "Create DIRECTORY and its parents under the caller's policy, from CWD."
  (run-command services (worktree-process-config config) (getf services :policy) cwd
               (vector "mkdir" "-p" directory)
               :signal signal))

(defun %existing-path-p (services path signal)
  "Whether PATH already exists in the filesystem provider's world."
  (let* ((fs (getf services :fs))
         (target (file-system-resolve fs path :signal signal)))
    (not (null (file-system-lstat fs target :signal signal)))))

(defun %pool-and-destination (services config repository-root branch signal)
  "Resolve the configured pool and the checkout destination under it."
  (let* ((fs (getf services :fs))
         (pool-target (file-system-resolve
                       fs (worktree-config-directory config)
                       :cwd repository-root :signal signal))
         (pool (file-system-process-path fs pool-target))
         (destination-target (file-system-resolve fs branch :cwd pool :signal signal)))
    (values pool (file-system-process-path fs destination-target))))

(defun create-worktree (services config agent request &key signal)
  "Create a fresh branch and checkout at a pinned local revision, then enter it.

SERVICES is the seam plist; CONFIG the resolved worktree configuration; AGENT the
calling agent whose current directory selects the source repository; REQUEST the
optional `:NAME' and `:FROM'.  Answers `(:PATH … :BRANCH … :BASE-COMMIT …
:REPOSITORY-ROOT …)'.

Existing branches or checkout paths fail; uncommitted files stay in the source
checkout.  Filters are disabled for the new checkout without changing Git config.
A failure after allocation retains the created artifacts and says so."
  (let* ((spec (resolve-worktree-request config request))
         (branch (getf spec :branch))
         (revision (getf spec :revision))
         (cwd (funcall (getf services :ensure-directory) agent signal)))
    (%git services config cwd (list "check-ref-format" (format nil "refs/heads/~a" branch))
          :signal signal)
    (let* ((root-output (%git services config cwd '("rev-parse" "--show-toplevel")
                              :signal signal))
           (root-target (file-system-resolve (getf services :fs)
                                             (%trim-newline (getf root-output :stdout))
                                             :cwd cwd :signal signal))
           (repository-root (file-system-process-path (getf services :fs) root-target)))
      (let* ((base (%git services config repository-root
                         (list "rev-parse" "--verify" "--end-of-options"
                               (format nil "~a^{commit}" revision))
                         :signal signal))
             (base-commit (%trim-newline (getf base :stdout))))
        (let ((existing (%git services config repository-root
                              (list "show-ref" "--verify" "--quiet"
                                    (format nil "refs/heads/~a" branch))
                              :signal signal :allowed-exit-codes '(0 1))))
          (when (zerop (getf existing :exit-code))
            (error "worktree branch already exists: ~a" branch)))
        (multiple-value-bind (pool path)
            (%pool-and-destination services config repository-root branch signal)
          (when (%existing-path-p services path signal)
            (error "worktree path already exists: ~a" path))
          (handler-case
              (progn
                ;; The pool is shared by every worktree: only its creator writes the
                ;; self-ignoring `.gitignore'.
                (unless (%existing-path-p services pool signal)
                  (%mkdir services config repository-root pool :signal signal))
                (%mkdir services config repository-root path :signal signal)
                (%git services config repository-root
                      (list "worktree" "add" "--no-checkout" "-b" branch "--" path base-commit)
                      :signal signal)
                (let* ((configured (%git services config path
                                         '("config" "--null" "--name-only" "--get-regexp"
                                           "^filter\\.")
                                         :signal signal :allowed-exit-codes '(0 1)))
                       (overrides (git-filter-overrides
                                   (git-filter-drivers (getf configured :stdout)))))
                  (%git services config path
                        (list "--work-tree" path "reset" "--hard" "--no-recurse-submodules"
                              base-commit)
                        :signal signal :env overrides))
                (let ((canonical (funcall (getf services :publish-directory)
                                          agent path signal)))
                  (list :path canonical
                        :branch branch
                        :base-commit base-commit
                        :repository-root repository-root)))
            (error (condition)
              (error "Could not finish worktree ~a at ~a. Any created checkout and branch are retained. ~a"
                     branch path condition))))))))
