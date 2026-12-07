;;;; lock.lisp --- the production image's package lock.
;;;;
;;;; A production image is not a development image: the native systems are not a
;;;; place a runtime plugin should be redefining functions into.  BUILD-IMAGE
;;;; locks them before saving, so the protection is part of the image rather
;;;; than a startup step a caller could skip.  Tests and the dev image stay
;;;; unlocked; RH2.4's acceptance only asks that the prod image exposes the lock.

(in-package #:eikonal.harness.boot.delivery)

(defparameter +locked-package-prefixes+
  '("EIKONAL.HARNESS.NATIVE." "EIKONAL.HARNESS.CORE.")
  "Package-name prefixes the production image locks before saving.

The API package is deliberately not locked: a host mounts context providers and
tools into it at runtime, and the API's own exports are pinned by tests instead.")

(defun lock-native-packages (&optional (prefixes +locked-package-prefixes+))
  "Lock every loaded package whose name starts with one of PREFIXES.

Answers the locked packages.  A prefix that matches nothing is not an error: a
minimal image legitimately loads only some native systems."
  (let ((locked '()))
    (dolist (package (list-all-packages))
      (let ((name (package-name package)))
        (when (and (some (lambda (prefix)
                           (uiop:string-prefix-p prefix name))
                         prefixes)
                   (not (sb-ext:package-locked-p package)))
          (sb-ext:lock-package package)
          (push package locked))))
    (nreverse locked)))
