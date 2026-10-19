;;;; github-connection.lisp --- what the pre-install GitHub check decides
;;;;
;;;; Port of the decision half of
;;;; `packages/boot/plugin-manager/src/github-connection.ts`: whether a spec is a
;;;; GitHub repository worth checking before pnpm runs, the repository URL
;;;; `git ls-remote` is asked about, and the environment that keeps Git from
;;;; prompting or using a credential helper.
;;;;
;;;; Differences from the original:
;;;;   Running Git is the caller's job
;;;;     The original spawns `git`, writes a bounded log and classifies the failure
;;;;     itself.  This port decides WHAT to run and with WHICH environment, so the
;;;;     package keeps no process dependency; the caller runs it and hands the
;;;;     output to `ATTRIBUTE-FAILURE' / `CLASSIFY-INSTALL-FAILURE'.
;;;;   The spec is a plist
;;;;     `(:kind :git :spec STRING :host STRING)' is the parsed install spec.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +github-check-environment+
  '(("LC_ALL" . "C")
    ("GIT_TERMINAL_PROMPT" . "0")
    ("GIT_ASKPASS" . "")
    ("SSH_ASKPASS" . "")
    ("SSH_ASKPASS_REQUIRE" . "never"))
  "The environment that keeps a Git check from prompting or authenticating.")

(defun github-repository-url (spec)
  "The HTTPS repository URL a git SPEC names, or NIL.

A `#fragment' is dropped, and the `github:', `gist:', and `git+' shorthands become
their HTTPS forms."
  (let ((spec-text (getf spec :spec)))
    (when (stringp spec-text)
      (let* ((without-fragment (subseq spec-text 0 (or (position #\# spec-text) (length spec-text))))
             (without-protocol
               (cond ((and (> (length without-fragment) 7)
                           (string-equal (subseq without-fragment 0 7) "github:"))
                      (concatenate 'string "https://github.com/"
                                   (subseq without-fragment 7)))
                     ((and (> (length without-fragment) 5)
                           (string-equal (subseq without-fragment 0 5) "gist:"))
                      (concatenate 'string "https://gist.github.com/"
                                   (subseq without-fragment 5)))
                     (t without-fragment))))
        (if (and (> (length without-protocol) 4)
                 (string-equal (subseq without-protocol 0 4) "git+"))
            (subseq without-protocol 4)
            without-protocol)))))

(defun github-host-p (host)
  "Whether HOST is github.com or one of its subdomains.

A port suffix is dropped first, because `github.com:443' names the same host."
  (let ((bare (if (plusp (length host))
                  (subseq host 0 (or (position #\: host) (length host)))
                  host)))
    (let ((bare (string-downcase bare)))
      (or (equal bare "github.com")
          (let ((suffix ".github.com"))
            (and (> (length bare) (length suffix))
                 (string-equal (subseq bare (- (length bare) (length suffix))) suffix)))))))

(defun github-check-target (spec)
  "The repository a pre-install GitHub check asks about, or NIL.

Only a git spec on GitHub is checked: an npm package, a local path, a tarball, and
any other host are left to pnpm."
  (when (eq (getf spec :kind) :git)
    (let ((host (getf spec :host)))
      (when (and (stringp host) (github-host-p host))
        (github-repository-url spec)))))

(defun github-check-argv (repository)
  "The Git command that asks REPOSITORY whether it is reachable.

The empty credential helper keeps the check from authenticating; `--' ends the
options so a repository spelled like one is still a repository."
  (list "git" "-c" "credential.helper=" "ls-remote" "--" repository "HEAD"))
