;;;; suite.lisp --- the test suite, its fixtures, and its entry point

(in-package #:dsh.boot.app-boot/tests)

(def-suite app-boot-suite
  :description "Common Lisp port of the harness boot glue.")

(in-suite app-boot-suite)

(defvar *directory* nil
  "Scratch directory the file-backed tests write their configuration files in.

Bound by RUN-TESTS, which also removes it again.")

(defvar *started* '()
  "The configuration each row of a mounted tree started with, most recent first.")

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun write-config-file (file content)
  "Write CONTENT to FILE, the way an editor rewrites a configuration file."
  (with-open-file (stream file :direction :output :if-exists :supersede
                                    :if-does-not-exist :create)
    (write-string content stream))
  file)

(defmacro with-config-file ((variable content) &body body)
  "Bind VARIABLE to the namestring of a fresh configuration file holding CONTENT."
  `(let ((,variable (namestring (merge-pathnames "config.lisp" *directory*))))
     (write-config-file ,variable ,content)
     ,@body))

(defun scratch-directory (name)
  "A fresh subdirectory of the scratch tree, as a directory pathname."
  (uiop:ensure-directory-pathname (merge-pathnames (format nil "~a/" name) *directory*)))

(defun write-env-file (directory content)
  "Write CONTENT as DIRECTORY's `.env`, creating DIRECTORY."
  (ensure-directories-exist directory)
  (write-config-file (namestring (merge-pathnames ".env" directory)) content))

(defmacro with-dsh-home ((home) &body body)
  "Bind `$DSH_HOME` to HOME for BODY, restoring what it held afterwards.

An unset variable is restored by pointing it at the default home, which
RESOLVE-DSH-HOME resolves to the same value.  A variable cannot be removed through
`(setf uiop:getenv)`, so that is the closest restoration there is."
  `(let ((previous (uiop:getenv "DSH_HOME")))
     (setf (uiop:getenv "DSH_HOME") ,home)
     (unwind-protect (progn ,@body)
       (setf (uiop:getenv "DSH_HOME")
             (or previous (dsh.util.home-paths:default-dsh-home))))))

(defun unique-name (prefix)
  "A variable name no other test uses, so one test cannot see another's value."
  (symbol-name (gensym prefix)))

(defun lines (&rest lines)
  "LINES joined by newlines, each of them terminated.

A Common Lisp string literal has no `\\n` escape, so a test that wants a file's
text spells its line breaks out through this."
  (format nil "~{~a~%~}" lines))

;;; ---------------------------------------------------------------------------
;;; Test plugins
;;; ---------------------------------------------------------------------------

(cordis:defplugin app-boot-ok () (ctx config)
  "Record the configuration the entry started with."
  (declare (ignore ctx))
  (push config *started*))

(cordis:defplugin app-boot-fail () (ctx config)
  "Fail the way a plugin whose own setup is broken does."
  (declare (ignore ctx config))
  (error "app-boot-fail refused to start"))

(cordis:defplugin app-boot-pending () (ctx config)
  "A plugin that does nothing, so an unsatisfied dependency is all that keeps it off."
  (declare (ignore ctx config)))

;;; ---------------------------------------------------------------------------
;;; Mounting entries
;;; ---------------------------------------------------------------------------

(defun make-test-loader ()
  "Return (VALUES CTX LOADER) with a loader installed on a fresh context."
  (let* ((ctx (cordis:make-context))
         (loader (cordis-loader:make-loader ctx)))
    (values ctx loader)))

(defun mount-entry (loader options)
  "Create and start OPTIONS as an entry of LOADER's tree, returning its fiber.

The plugin loads inside ENTRY-TREE-CREATE, so a plugin body that signals leaves the
failure on the fiber rather than letting it out."
  (let ((id (cordis-loader:entry-tree-create loader options)))
    (cordis-loader:entry-fiber (cordis-loader:entry-tree-resolve loader id))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let ((*directory* (uiop:ensure-directory-pathname
                      (format nil "/tmp/dsh-app-boot-~a/" (random 1000000)))))
    (ensure-directories-exist *directory*)
    (unwind-protect
         (let* ((results (run 'app-boot-suite))
                (passed (results-status results)))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: dsh.boot.app-boot Common Lisp port~%" passed)
           (unless passed
             (error "dsh.boot.app-boot test suite failed"))
           t)
      (uiop:delete-directory-tree *directory* :validate t :if-does-not-exist :ignore))))
