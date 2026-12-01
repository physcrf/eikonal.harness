;;;; bootstrap.lisp --- the common preamble for the harness checkout's scripts
;;;;
;;;; Loaded by tools/check-warnings.lisp and tools/run-tests.lisp:
;;;;
;;;;   (load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
;;;;
;;;; It loads Quicklisp, redirects compilation output into the checkout (a
;;;; sandboxed run may not write ~/.cache/common-lisp), and registers the
;;;; workspace's `.asd' directories as a source registry.
;;;;
;;;; The fasl cache lives in the checkout, not in the workspace root: the
;;;; workspace may be read-only while this checkout is writable, and writing one
;;;; level up fails with "Read-only file system" on the first recompile — which
;;;; looks like a broken probe rather than a permission limit.

(cl:in-package #:cl-user)

(load (merge-pathnames "setup.lisp"
                       (merge-pathnames ".quicklisp/"
                                        (user-homedir-pathname))))

(defparameter *checkout*
  (merge-pathnames "../" (directory-namestring *load-truename*))
  "This checkout's root (this file lives in tools/).")

(defparameter *workspace*
  (let ((override (uiop:getenv "HARNESS_WORKSPACE")))
    (if (and override (plusp (length override)))
        (uiop:ensure-directory-pathname override)
        (uiop:pathname-parent-directory-pathname *checkout*)))
  "The directory holding the sibling checkouts; HARNESS_WORKSPACE overrides it.")

(defparameter *fasl*
  (let ((override (uiop:getenv "HARNESS_FASL_DIR")))
    (if (and override (plusp (length override)))
        (uiop:ensure-directory-pathname override)
        (merge-pathnames "_harness-fasl/" *checkout*)))
  "Compilation output; HARNESS_FASL_DIR overrides it.")

(ensure-directories-exist *fasl*)
(setf asdf:*user-cache* (merge-pathnames "user-cache/" *fasl*))
(asdf:initialize-output-translations
 `(:output-translations
   (,(merge-pathnames "**/*.*" *workspace*)
    ,(merge-pathnames "**/*.*" *fasl*))
   :inherit-configuration))

(defun use-fasl-directory (directory)
  "Point compilation output and the user cache at DIRECTORY."
  (setf *fasl* (uiop:ensure-directory-pathname directory))
  (ensure-directories-exist *fasl*)
  (setf asdf:*user-cache* (merge-pathnames "user-cache/" *fasl*))
  (asdf:initialize-output-translations
   `(:output-translations
     (,(merge-pathnames "**/*.*" *workspace*)
      ,(merge-pathnames "**/*.*" *fasl*))
     :inherit-configuration)))

(defun asd-directories (root &optional (ignored '(".git" "_harness-fasl"
                                                  "_eikonal-fasl" "dist")))
  "Every directory under ROOT that directly contains an `.asd', skipping IGNORED."
  (let ((result '()))
    (labels ((walk (directory)
               (dolist (sub (uiop:subdirectories directory))
                 (let ((name (car (last (pathname-directory sub)))))
                   ;; A checkout-local HOME (`.scratch-home`, `.ci-home`) can
                   ;; hold a whole Quicklisp tree; its `.asd' files are not this
                   ;; checkout's systems.  Skip every dot-directory, as
                   ;; tools/run-tests.lisp and tools/check-asd-coverage.py do.
                   (unless (or (member name ignored :test #'string-equal)
                               (and (plusp (length name))
                                    (char= (char name 0) #\.)))
                     (when (directory (merge-pathnames "*.asd" sub))
                       (pushnew sub result :test #'equal))
                     (walk sub))))))
      (when (directory (merge-pathnames "*.asd" root))
        (pushnew root result :test #'equal))
      (walk root))
    (nreverse result)))

(asdf:initialize-source-registry
 `(:source-registry
   ;; Register this checkout precisely first, then the workspace tree.  A
   ;; `git worktree' copy would otherwise leave two copies of every `.asd'.
   ,@(mapcar (lambda (directory) `(:directory ,directory))
             (asd-directories *checkout*))
   (:tree ,*workspace*)
   :inherit-configuration))
