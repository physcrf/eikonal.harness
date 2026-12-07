;;;; check-package-lock.lisp --- the production image's lock actually bites.
;;;;
;;;;   sbcl --non-interactive --load tools/check-package-lock.lisp
;;;;
;;;; Locks the native packages the way BUILD-IMAGE does, then proves:
;;;;   * a native package reports locked;
;;;;   * defining a function in it is refused;
;;;;   * the API package stays unlocked, because a host mounts providers/tools
;;;;     into it at runtime.
;;;; The script unlocks what it locked before exiting, so a REPL run leaves the
;;;; image usable.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(handler-bind ((warning #'muffle-warning))
  (asdf:load-system "eikonal.harness.boot.delivery")
  (asdf:load-system "eikonal.harness.api"))

(defun probe ()
  (let* ((native (find-package "EIKONAL.HARNESS.NATIVE.TOOLS"))
         (api (find-package "EIKONAL.HARNESS.API"))
         (locked (eikonal.harness.boot.delivery:lock-native-packages))
         (definition-refused
           (handler-case
               (progn
                 (eval '(defun eikonal.harness.native.tools::probe-lock () nil))
                 nil)
             (error () t))))
    (unwind-protect
         (progn
           (format t "~&LOCKED-PACKAGES ~d~%" (length locked))
           (format t "~&NATIVE-LOCKED ~s~%" (sb-ext:package-locked-p native))
           (format t "~&DEFINITION-REFUSED ~s~%" definition-refused)
           (format t "~&API-UNLOCKED ~s~%" (not (sb-ext:package-locked-p api))))
      (dolist (package locked)
        (ignore-errors (sb-ext:unlock-package package))))))

(probe)
