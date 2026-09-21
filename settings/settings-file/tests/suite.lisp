;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:dsh.settings.settings-file/tests)

(def-suite settings-file-suite
  :description "The file-backed settings provider: reading, writing, and reconciling.")

(in-suite settings-file-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun make-scratch-dir ()
  "Create a fresh directory under the temporary directory and answer its path."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/dsh-settings-file-~6,'0x" base (incf *counter*))
        when (handler-case (progn (ensure-directories-exist
                                   (uiop:ensure-directory-pathname path))
                                  t)
               (error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink.

A fixture holds a symlink pointing outside its own tree, and following one would
delete the target, so every entry is inspected with LSTAT first."
  (let ((stats (handler-case (sb-posix:lstat path)
                 (sb-posix:syscall-error () nil))))
    (when stats
      (let ((mode (sb-posix:stat-mode stats)))
        (cond ((sb-posix:s-islnk mode) (sb-posix:unlink path))
              ((sb-posix:s-isdir mode)
               (let ((base (uiop:ensure-directory-pathname path)))
                 (dolist (entry (append (uiop:directory-files base)
                                        (uiop:subdirectories base)))
                   (remove-tree (strip-slashes (namestring entry)))))
               (sb-posix:rmdir path))
              (t (sb-posix:unlink path))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun document-path (directory &optional (name "settings.json"))
  "The document path inside DIRECTORY."
  (format nil "~a/~a" (strip-slashes directory) name))

(defun read-text (path)
  "PATH's content, read as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

(defun write-text (path content)
  "Write CONTENT to PATH with the process's default permissions."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defun document (path)
  "PATH read back as the port's JSON value model."
  (dsh.util.json:json-parse (read-text path)))

(defun permission-bits (path)
  "PATH's permission bits, without the file-type bits."
  (logand (sb-posix:stat-mode (sb-posix:lstat path)) #o777))

(defun symlink-p (path)
  "Whether PATH is itself a symbolic link."
  (sb-posix:s-islnk (sb-posix:stat-mode (sb-posix:lstat path))))

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun boot-fiber (config)
  "Load the file provider with CONFIG and answer (VALUES CTX FIBER).

A rejected configuration or a failing load leaves the fiber in the :FAILED state
rather than signalling, so this is what a test uses when it expects a mount to go
wrong."
  (let ((ctx (cordis:make-context)))
    (values ctx (cordis:context-plugin ctx 'file-settings-provider config))))

(defun boot (config)
  "Load the file provider with CONFIG and answer CTX, requiring the service."
  (multiple-value-bind (ctx fiber) (boot-fiber config)
    (when (cordis:fiber-error fiber)
      (error (cordis:fiber-error fiber)))
    (unless (cordis:context-get ctx 'settings)
      (error "the file settings provider did not mount"))
    ctx))

(defun boot-at (directory &optional (name "settings.json"))
  "Load the file provider with a document inside DIRECTORY."
  (boot (list :path (document-path directory name))))

(defun boot-error (config)
  "The error a mount with CONFIG failed with, or NIL when it succeeded."
  (multiple-value-bind (ctx fiber) (boot-fiber config)
    (declare (ignore ctx))
    (cordis:fiber-error fiber)))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

;;; ---------------------------------------------------------------------------
;;; Schemas
;;; ---------------------------------------------------------------------------

(defun const-union (&rest values)
  "A schema accepting exactly one of VALUES."
  (schemastery:schema-union (mapcar #'schemastery:schema-const values)))

(defun theme-schema ()
  "The flat namespace the suite registers most often."
  (schemastery:schema-object
   (list :theme (schemastery:schema-default (const-union "dark" "light") "dark")
         :font-size (schemastery:schema-default (schemastery:schema-number) 14))))

(defun theme-section (path &optional (ns "ui-theme"))
  "The NS section of the document at PATH.

The document's own keys are namespace names, so they are strings and GETF, which
is EQ, cannot read one."
  (nth-value 0 (dsh.util.json:json-object-field (document path) ns)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status.  Every scratch
directory the run created is removed again."
  (let ((*scratch-dirs* '())
        (*counter* 0))
    (unwind-protect
         (let* ((results (run 'settings-file-suite))
                (passed (results-status results)))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness file-backed settings provider Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness file-backed settings provider test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (ignore-errors (remove-tree directory))))))
