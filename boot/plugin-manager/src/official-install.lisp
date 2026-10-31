;;;; official-install.lisp --- how an official bundle is offered from this installation
;;;;
;;;; Port of `packages/boot/plugin-manager/src/official-install-target.ts': a published
;;;; installation offers `name@version', while a source checkout offers a `link:' to the
;;;; workspace package — and refuses an incomplete checkout instead of silently falling
;;;; back to the registry.
;;;;
;;;; Differences from the original:
;;;;   The filesystem facts are arguments
;;;;     The original reads manifests, resolves symlinks, and stats files.  This port
;;;;     takes those facts as a plist, so the decision is testable without a checkout:
;;;;       (:anchor-name …            the installation's package name
;;;;        :anchor-path …            the real path of the installation's package.json
;;;;        :dependencies ((NAME . VALUE) …)
;;;;        :root-manifest-p BOOL     whether the workspace root manifest exists
;;;;        :root-name …              the workspace root's package name
;;;;        :root …                   the workspace root directory
;;;;        :packages ((:name … :version … :private … :bundle … :directory …
;;;;                    :main-exists-p … :missing-patches (…) ) …))
;;;;   An answer is a plist
;;;;     `(:spec … :version …)' on success; a refusal signals a simple error whose text is
;;;;     the original's message.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +source-package-name+ "@deepseek-ai/dsh"
  "The installation package name a source checkout carries.")

(defparameter +workspace-root-name+ "@deepseek-ai/dsh-root"
  "The workspace root's package name.")

(defun source-installation-p (facts)
  "Whether FACTS describe a source checkout rather than a published installation."
  (and (equal (getf facts :anchor-name) +source-package-name+)
       (some (lambda (entry) (ppcre:scan "^workspace:" (cdr entry)))
             (getf facts :dependencies))))

(defun %official-refusal (name format-control &rest arguments)
  (apply #'error (concatenate 'string "Official bundle " name ": " format-control)
         arguments))

(defun official-bundle-install-target (name version facts)
  "The spec and version an installation offers for official bundle NAME.

A published installation answers `name@version'.  A source checkout answers
`link:<directory>' after proving the workspace package, its built runtime, and its
bundle patches are all present."
  (unless (source-installation-p facts)
    (return-from official-bundle-install-target
      (list :spec (format nil "~a@~a" name version) :version version)))
  (let ((root (getf facts :root)))
    ;; The anchor must be the CLI manifest of a complete workspace checkout.
    (unless (and (equal (getf facts :anchor-path)
                        (format nil "~a/apps/cli/package.json"
                                (string-right-trim "/" root)))
                 (getf facts :root-manifest-p)
                 (equal (getf facts :root-name) +workspace-root-name+))
      (%official-refusal name
                         "source DSH installation ~a requires its complete workspace checkout"
                         (getf facts :anchor-path)))
    (let ((matches (remove-if-not (lambda (package)
                                    (equal (getf package :name) name))
                                  (getf facts :packages))))
      (unless (= 1 (length matches))
        (%official-refusal name
                           "expected one workspace package in ~a, found ~a; restore the checkout and run pnpm install"
                           root (length matches)))
      (let ((package (first matches)))
        (unless (and (equal (getf package :version) version)
                     (not (getf package :private))
                     (getf package :bundle))
          (%official-refusal name
                             "~a/~a/package.json must declare a public bundle at DSH version ~a"
                             (string-right-trim "/" root) (getf package :directory) version))
        (unless (getf package :main-exists-p)
          (%official-refusal name
                             "built runtime is missing in ~a; run pnpm install and pnpm run build in ~a"
                             (getf package :directory) root))
        (when (getf package :missing-patches)
          (%official-refusal name
                             "bundle patch ~a is missing; restore the checkout"
                             (first (getf package :missing-patches))))
        (list :spec (format nil "link:~a" (getf package :directory))
              :version version)))))

;;; ---------------------------------------------------------------------------
;;; Host-platform admission
;;; ---------------------------------------------------------------------------

(define-condition unsupported-bundle-platform-error (plugin-manager-error)
  ((platforms :initarg :platforms :reader unsupported-bundle-platform-error-platforms)
   (platform :initarg :platform :reader unsupported-bundle-platform-error-platform))
  (:default-initargs :code :unsupported-platform)
  (:documentation
   "An official bundle whose binaries exist only on other Host platforms.")
  (:report (lambda (condition stream)
             (format stream "Bundle supports Host platforms ~{~a~^, ~}; the DSH Host is running ~a"
                     (unsupported-bundle-platform-error-platforms condition)
                     (unsupported-bundle-platform-error-platform condition)))))

(defun bundle-platform-error (package-name &optional
                                           (platform eikonal.harness.util.official-bundles:*host-platform*))
  "The unsupported-platform condition PACKAGE-NAME meets on PLATFORM, or NIL."
  (let ((platforms (eikonal.harness.util.official-bundles:official-bundle-platforms package-name)))
    (when (and platforms
               (not (member platform platforms :test #'string=)))
      (make-condition 'unsupported-bundle-platform-error
                      :platforms platforms :platform platform))))

(defun assert-bundle-platform (package-name &optional
                                            (platform eikonal.harness.util.official-bundles:*host-platform*))
  "Signal when PACKAGE-NAME does not run on PLATFORM."
  (let ((error (bundle-platform-error package-name platform)))
    (when error (error error)))
  nil)
