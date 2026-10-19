;;;; runtime.lisp --- the primary runtime manifest and its dependency paths
;;;;
;;;; Port of `packages/skill/tool-workspace-dependencies/src/index.ts': the
;;;; validation and legacy normalization of `runtime.json', and the absolute
;;;; interpreter and library locations a workspace needs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The manifest is a string-keyed plist
;;;;     `PrimaryRuntimeManifest' is a record of wire names; the plist keeps them,
;;;;     and an absent optional member is omitted.
;;;;   The paths are strings joined with "/"
;;;;     `join(root, …)' is a POSIX-style join here; Windows separators are not
;;;;     produced, because the payload paths are the same names on every host the
;;;;     port runs on.
;;;;   Copying and alias inspection are not ported
;;;;     `copyPrimaryRuntime' and `primaryRuntimePythonAliases' need symlink and
;;;;     recursive-copy primitives the port does not expose; only the pure
;;;;     validation and path resolution are here.  See log.md.

(in-package #:eikonal.harness.skill.tool-workspace-dependencies)

(define-condition primary-runtime-error (error)
  ((message :initarg :message :reader primary-runtime-error-message))
  (:report (lambda (condition stream)
             (write-string (primary-runtime-error-message condition) stream)))
  (:documentation "Malformed or mixed primary runtime metadata."))

(defun %invalid ()
  (error 'primary-runtime-error :message "primary runtime: invalid metadata"))

(defparameter +version-scanner+
  (ppcre:create-scanner "^\\d+\\.\\d+\\.\\d+(?:[-+][\\w.-]+)?$")
  "The component version grammar.")

(defparameter +digest-scanner+ (ppcre:create-scanner "^[a-f0-9]{64}$")
  "The payload digest grammar (a lowercase SHA-256).")

(defparameter +package-name-scanner+ (ppcre:create-scanner "^[A-Za-z0-9][A-Za-z0-9._-]*$")
  "The distribution name grammar.")

(defparameter +package-version-scanner+ (ppcre:create-scanner "^\\d[\\w.!+-]*$")
  "The distribution version grammar.")

(defparameter +platforms+ '("win32" "darwin" "linux"))
(defparameter +architectures+ '("x64" "arm64"))

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun %present-p (object name)
  (nth-value 1 (json-object-field object name)))

(defun %version-p (value)
  (and (stringp value) (ppcre:scan +version-scanner+ value) t))

(defun %distribution-map-p (value)
  (and (json-object-p value)
       (loop for (name version) on value by #'cddr
             always (and (ppcre:scan +package-name-scanner+ name)
                         (stringp version)
                         (ppcre:scan +package-version-scanner+ version)))))

(defun %normalized-name (name)
  "A distribution name normalized the way pip compares names."
  (string-downcase (ppcre:regex-replace-all "[-_.]+" name "-")))

(defun parse-primary-runtime (value)
  "Validate payload JSON and normalize legacy component fields to top-level versions.

Answers the canonical plist with one Python distribution map and no components
field.  Signals PRIMARY-RUNTIME-ERROR for malformed or mixed formats, duplicate
distribution names, or inconsistent legacy metadata."
  (unless (json-object-p value)
    (%invalid))
  (let* ((legacy (%present-p value "components"))
         (versions (if legacy (%field value "components") value)))
    (when (or (not (json-object-p versions))
              (and legacy
                   (some (lambda (key) (%present-p value key)) '("python" "node" "pnpm"))))
      (%invalid))
    (let ((desktop-version (%field value "desktopVersion"))
          (platform (%field value "platform"))
          (arch (%field value "arch"))
          (payload-digest (%field value "payloadDigest"))
          (python (%field versions "python"))
          (node (%field versions "node"))
          (pnpm (%field versions "pnpm")))
      (when (or (not (and (stringp desktop-version) (plusp (length desktop-version))))
                (not (and (stringp platform) (member platform +platforms+ :test #'equal)))
                (not (and (stringp arch) (member arch +architectures+ :test #'equal)))
                (not (%version-p python))
                (and node (not (%version-p node)))
                (and pnpm (or (not (%version-p pnpm)) (null node)))
                (and payload-digest
                     (not (and (stringp payload-digest)
                               (ppcre:scan +digest-scanner+ payload-digest))))
                (not (json-object-p (if (and (null (%present-p value "pythonPackages")) legacy)
                                        +empty-object+
                                        (%field value "pythonPackages"))))
                (not (%distribution-map-p (if (and (null (%present-p value "pythonPackages")) legacy)
                                              +empty-object+
                                              (%field value "pythonPackages")))))
        (%invalid))
      (let* ((python-packages (if (and (null (%present-p value "pythonPackages")) legacy)
                                  +empty-object+
                                  (%field value "pythonPackages")))
             (seen (make-hash-table :test #'equal)))
        (loop for (name version) on python-packages by #'cddr
              do (let ((normalized (%normalized-name name)))
                   (when (gethash normalized seen)
                     (%invalid))
                   (setf (gethash normalized seen) version)))
        ;; Only the old on-disk format duplicates these versions; the distribution
        ;; map alone is authoritative in new manifests.
        (when legacy
          (dolist (name '("numpy" "pandas"))
            (unless (%version-p (%field versions name))
              (%invalid))
            (let ((version (gethash name seen)))
              (when (and version (not (equal version (%field versions name))))
                (error 'primary-runtime-error
                       :message (format nil "primary runtime: conflicting ~a distribution version" name))))))
        (append (list :desktop-version desktop-version
                      :platform platform
                      :arch arch)
                (when payload-digest
                  (list :payload-digest payload-digest))
                (list :python python)
                (when node (list :node node))
                (when pnpm (list :pnpm pnpm))
                (list :python-packages python-packages))))))

(defun %join (&rest parts)
  (format nil "~{~a~^/~}" parts))

(defun %python-short (python)
  "The `major.minor' prefix the payload directory names."
  (format nil "~{~a~^.~}" (subseq (uiop:split-string python :separator ".") 0 2)))

(defun workspace-dependency-paths (root manifest)
  "Resolve platform-specific interpreter and library locations without changing the environment.

ROOT is the absolute payload or installation directory; answers a plist of
`:PYTHON', optional `:NODE'/`:NODE-PACKAGES'/`:PNPM', `:PYTHON-PACKAGES', and
`:PYTHON-DISTRIBUTIONS'."
  (let* ((dependencies (%join root "dependencies"))
         (windows (equal (getf manifest :platform) "win32"))
         (node (when (getf manifest :node)
                 (list :node (%join dependencies "node" "bin"
                                    (if windows "node.exe" "node"))
                       :node-packages (%join dependencies "node" "node_modules"))))
         (pnpm (when (getf manifest :pnpm)
                 (list :pnpm (%join dependencies "pnpm" "bin" "pnpm.mjs")))))
    (append (list :python (%join dependencies "python"
                                 (if windows "python.exe" "bin/python3")))
            node
            pnpm
            (list :python-packages
                  (%join dependencies "python"
                         (if windows "Lib" (format nil "lib/python~a" (%python-short (getf manifest :python))))
                         "site-packages")
                  :python-distributions (getf manifest :python-packages)))))
