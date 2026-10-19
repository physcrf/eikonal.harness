;;;; installed.lisp --- what an install spec would add, and what is already there
;;;;
;;;; Port of `dependencySpec', `specPackageName', and the known-package set in
;;;; `packages/boot/plugin-manager/src/index.ts'.  These are the decisions an
;;;; install makes before any package manager runs: the spec a recorded dependency
;;;; resolves to, the package a spec names, and whether that package is already
;;;; installed.
;;;;
;;;; Differences from the original:
;;;;   The profile facts are arguments
;;;;     A manifest is a plist of `:dsh' and `:dependencies', an installation the same,
;;;;     and a local directory's name comes from a `NAME-OF' function, so nothing
;;;;     here reads the filesystem.
;;;;   A local path is resolved with UIOP
;;;;     `resolve(profileDir, path)' is a merge against the profile directory, with
;;;;     a leading `~' expanded first, as the original does.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +non-registry-value+
  (ppcre:create-scanner
   "^(?!(?:npm|jsr|workspace|catalog):)[a-z][a-z0-9+.-]*:|^[^@/:\\s]+@[^:/\\s]+:")
  "A recorded value pnpm resolves outside a registry.")

(defparameter +http-user-info+
  (ppcre:create-scanner "^((?:git\\+)?https?://)[^/]*@")
  "The user information of an http(s) URL, which holds a password or token.")

(defun dependency-spec (name recorded profile-directory &optional (package-name name))
  "The spec `pnpm add' accepts for a dependency the manifest records.

A git address, URL, or other non-registry value is the recorded value without the
user information of an http(s) URL; a `file:' or `link:' path becomes absolute
against PROFILE-DIRECTORY; a registry range follows the name after `@'.  A package
installed under a name other than its own is named explicitly."
  (let* ((protocol (cond ((and (> (length recorded) 5)
                               (equal (subseq recorded 0 5) "file:")) "file")
                         ((and (> (length recorded) 5)
                               (equal (subseq recorded 0 5) "link:")) "link")
                         (t nil)))
         (spec
           (cond
             (protocol
              (let* ((path (subseq recorded 5))
                     (expanded (if (ppcre:scan "^~(?=$|[\\\\/])" path)
                                   (concatenate 'string (string-right-trim "/" (namestring (user-homedir-pathname)))
                                                (subseq path 1))
                                   path)))
                (format nil "~a:~a" protocol
                        (uiop:unix-namestring
                         (uiop:merge-pathnames* (uiop:parse-unix-namestring expanded)
                                                (uiop:ensure-directory-pathname
                                                 profile-directory))))))
             ((ppcre:scan +non-registry-value+ recorded)
              (ppcre:regex-replace +http-user-info+ recorded "\\1"))
             (t (return-from dependency-spec (format nil "~a@~a" name recorded))))))
    (if (equal package-name name)
        spec
        (format nil "~a@~a" name spec))))

(defun %parsed-for-registry (spec)
  "SPEC's parsed form; a spec the parser refuses is treated as a registry name."
  (handler-case (parse-install-spec spec)
    (invalid-install-spec-error ()
      (list :kind :registry :spec spec :name spec))))

(defun spec-package-name (spec dependencies profile-directory &optional (name-of nil))
  "The package SPEC names before any package manager runs, or NIL.

A registry spec names itself; a local directory names the package its manifest
declares, through NAME-OF (a function of the directory path); a git or tarball
spec names the dependency whose recorded spec is that same spec."
  (let ((parsed (%parsed-for-registry spec)))
    (case (getf parsed :kind)
      (:registry (getf parsed :name))
      (:path (and name-of (funcall name-of (getf parsed :path))))
      (t
       (let ((candidates (if (and (eq (getf parsed :kind) :tarball)
                                  (getf parsed :path))
                             (list spec (format nil "file:~a" (getf parsed :path)))
                             (list spec))))
         (loop for (dependency . saved) in dependencies
               when (member (dependency-spec dependency saved profile-directory)
                            candidates :test #'equal)
                 return dependency))))))

(defun known-packages (manifest &optional (installation nil))
  "Every package the profile already knows, as a list of names.

The manifest's bundle selection, its saved dependencies, and the installation's
dependencies together are what an install refuses as already present."
  (let ((names '()))
    ;; The bundle selection is a JSON array, so it is a vector here.
    (loop for name across (or (getf (getf (getf manifest :dsh) :profile) :bundles) #())
          do (pushnew name names :test #'equal))
    ;; A saved dependency list is an alist of name to recorded value.
    (dolist (entry (getf manifest :dependencies))
      (pushnew (car entry) names :test #'equal))
    (dolist (entry (getf installation :dependencies))
      (pushnew (car entry) names :test #'equal))
    (nreverse names)))

(defun already-installed-reason (spec dependencies profile-directory known
                                 &optional (name-of nil))
  "The refusal message when SPEC names a package that is already installed.

Answers NIL when the spec names an unknown package, or when only the installation
could tell what it names."
  (let ((name (spec-package-name spec dependencies profile-directory name-of)))
    (when (and name (member name known :test #'equal))
      (format nil "~a is already installed" name))))
