;;;; commands.lisp --- the plugin command surface
;;;;
;;;; The command half of `packages/boot/plugin-manager': `install', `remove', and `list'
;;;; are decisions about *what* to do — the target, the gates, the report — while the work
;;;; itself (pnpm, bundles, profiles) is supplied.  This file is the boundary between them.
;;;;
;;;; Differences from the original:
;;;;   The command is a plist
;;;;     `(:kind :install|:remove|:list [:name …] [:version …] [:registry …])'.  The
;;;;     original parses with Commander and forwards to pnpm; here parsing is the decision
;;;;     layer and forwarding is the caller's `:run' seam.
;;;;   Dispatch answers an outcome, not a process
;;;;     `RUN-PLUGIN-COMMAND' answers `(:kind … :status :ok|:refused [:message …])', so a
;;;;     caller decides how to print and what status to exit with.

(in-package #:eikonal.harness.boot.plugin-manager)

(define-condition plugin-command-error (error)
  ((message-text :initarg :message-text :reader plugin-command-error-message))
  (:report (lambda (condition stream)
             (write-string (plugin-command-error-message condition) stream))))

(defparameter +plugin-commands+ '("install" "remove" "list")
  "The command names the surface accepts.")

(defparameter +plugin-command-aliases+ '(("add" . "install") ("rm" . "remove"))
  "The short forms `dsh plugin' forwards, mapped to their command.")

(defun plugin-command-name (text)
  "TEXT resolved to one accepted command name, or refused."
  (let ((canonical (or (cdr (assoc text +plugin-command-aliases+ :test #'equal))
                       text)))
    (unless (member canonical +plugin-commands+ :test #'equal)
      (error 'plugin-command-error
             :message-text (format nil "unknown plugin command ~s" text)))
    canonical))

(defun parse-plugin-command (argv)
  "ARGV parsed into one plugin command.

The first token is the command; `install' and `remove' need a package name, and
`--registry', `--version' may follow.  An argument the command cannot use is refused here
rather than forwarded to pnpm, where the failure would name a flag nothing handles."
  (let ((argv (coerce argv 'vector)))
    (when (zerop (length argv))
      (error 'plugin-command-error
             :message-text "plugin needs a command (install, remove, or list)"))
    (let* ((kind (plugin-command-name (aref argv 0)))
           (arguments (loop for index from 1 below (length argv)
                            collect (aref argv index)))
           (name nil) (version nil) (registry nil) (positional '()))
      (loop while arguments
            do (let ((argument (pop arguments)))
                 (cond
                   ((equal argument "--registry")
                    (unless arguments
                      (error 'plugin-command-error
                             :message-text "--registry needs a URL"))
                    (setf registry (pop arguments)))
                   ((equal argument "--version")
                    (unless arguments
                      (error 'plugin-command-error
                             :message-text "--version needs a version"))
                    (setf version (pop arguments)))
                   ((and (plusp (length argument)) (char= (char argument 0) #\-))
                    (error 'plugin-command-error
                           :message-text (format nil "unknown plugin option ~s" argument)))
                   (t (setf positional (append positional (list argument)))))))
      (when positional
        (setf name (first positional))
        (when (cdr positional)
          (error 'plugin-command-error
                 :message-text (format nil "~a takes one package name, got ~{~a~^ ~}"
                                       kind (cdr positional)))))
      (when (and (equal kind "list") name)
        (error 'plugin-command-error
               :message-text "list takes no package name"))
      (when (and (member kind '("install" "remove") :test #'equal) (null name))
        (error 'plugin-command-error
               :message-text (format nil "~a needs a package name" kind)))
      (when (and version (not (equal kind "install")))
        (error 'plugin-command-error
               :message-text "--version applies to install"))
      (append (list :kind (intern (string-upcase kind) :keyword) :name name)
              (when version (list :version version))
              (when registry (list :registry registry))))))

(defun run-plugin-command (command deps)
  "COMMAND executed through DEPS, answering its outcome.

DEPS supplies `:install' (a function of the command), `:remove' (a function of the
command), and `:list' (a function of no arguments).  A signal from one of them is the
command's refusal: the outcome carries the condition's text, so the caller can print it
without knowing which seam failed."
  (let ((kind (getf command :kind)))
    (handler-case
        (progn
          (case kind
            (:install (funcall (getf deps :install) command))
            (:remove (funcall (getf deps :remove) command))
            (:list (funcall (getf deps :list))))
          (list :kind kind :status :ok))
      (error (condition)
        (list :kind kind :status :refused
              :message (princ-to-string condition)
              :code (and (typep condition 'plugin-manager-error)
                         (plugin-manager-error-code condition)))))))

;;; ---------------------------------------------------------------------------
;;; Forwarding to pnpm
;;; ---------------------------------------------------------------------------

(defun plugin-pnpm-arguments (command)
  "The pnpm argv COMMAND forwards, in the profile directory.

`install' becomes `add' — a pinned version rides in the spec, as `name@version', which is
how pnpm spells one — `remove' becomes `remove', and `list' becomes `list'.  A stated
registry becomes its flag, after the positional arguments so pnpm reads it the same way a
user typing the command would."
  (let ((kind (getf command :kind))
        (name (getf command :name))
        (version (getf command :version))
        (registry (getf command :registry)))
    (append
     (case kind
       (:install (list "add" (if version (format nil "~a@~a" name version) name)))
       (:remove (list "remove" name))
       (:list (list "list")))
     (when registry (list "--registry" registry)))))

(defun make-plugin-command-deps (&key run platform)
  "DEPS whose three seams forward to RUN, a function of one argv list.

RUN is the process seam: it takes the argv and answers nothing on success, signalling on
failure.  Keeping it a seam means the command surface can be tested — and, eventually,
driven by something other than a child process — without changing what is forwarded.

An install of an official bundle is admitted only when its `platforms' declaration
covers PLATFORM (default: this Host), which is where an unavailable offer is refused
before pnpm runs."
  (unless run
    (error "plugin commands need a runner"))
  (list :install (lambda (command)
                   (assert-bundle-platform (getf command :name)
                                           (or platform eikonal.harness.util.official-bundles:*host-platform*))
                   (funcall run (plugin-pnpm-arguments command)))
        :remove (lambda (command) (funcall run (plugin-pnpm-arguments command)))
        :list (lambda () (funcall run (plugin-pnpm-arguments (list :kind :list))))))

(defun plugin-command-line (command)
  "COMMAND as the line a user typed, for a report."
  (format nil "dsh plugin ~{~a~^ ~}" (plugin-pnpm-arguments command)))

(defun plugin-outcome-text (outcome)
  "The one line a caller prints for OUTCOME.

A refusal keeps the condition's own text: it is the only thing that says *why*, and a
generic \"failed\" would lose it."
  (if (eq (getf outcome :status) :ok)
      (format nil "~(~a~) ok" (getf outcome :kind))
      (format nil "~(~a~) refused: ~a" (getf outcome :kind) (getf outcome :message))))

(defparameter +plugin-package-manager+ "pnpm"
  "The package manager a profile's plugin commands run.")

(defun plugin-run-spec (command profile-directory &key env)
  "The spawn spec that runs COMMAND inside PROFILE-DIRECTORY.

The program is named explicitly rather than through a shell: the arguments were parsed
here, so a second parse by a shell is exactly the injection surface this avoids.  Stdin is
ignored — pnpm's menu is not a conversation — and ENV is whatever the caller scrubbed."
  (list :argv (coerce (cons +plugin-package-manager+
                           (plugin-pnpm-arguments command))
                      'vector)
        :cwd profile-directory
        :env (or env '())
        :stdin :ignore))

(defun plugin-command-runner (spawn profile-directory &key env)
  "A `:run' seam that spawns COMMAND through SPAWN in PROFILE-DIRECTORY.

SPAWN is the subprocess service's `SUBPROCESS-SPAWN'.  The seam answers the live handle
and does not wait: the caller owns the teardown ladder, as the service's contract says."
  (lambda (command)
    (funcall spawn (plugin-run-spec command profile-directory :env env))))
