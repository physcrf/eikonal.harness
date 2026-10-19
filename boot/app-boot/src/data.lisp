;;;; data.lisp --- reading configuration data, and the path helpers that find it
;;;;
;;;; A configuration file in this port is Lisp data: read, never loaded, and read
;;;; in CORDIS-LOADER/CONFIG, which is the package an `(:expr FORM)` node's scope
;;;; lives in.  `cordis-include` reads its own file the same way; this is the copy
;;;; app boot needs for the files it reads before any include exists -- the root
;;;; configuration it mounts and the patch layers it applies to it.
;;;;
;;;; The path helpers here are the four `node:path` operations app boot uses.
;;;; Paths stay strings rather than pathnames, for the reason home-paths gives:
;;;; the values are compared for equality and handed to configuration
;;;; expressions, and a directory pathname's namestring ends in a separator the
;;;; original's value does not have.  The lexical work is delegated to
;;;; `eikonal.harness.util.home-paths`, which already resolves `.` and `..`.

(in-package #:eikonal.harness.boot.app-boot)

(defun %cwd ()
  "The working directory, as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun %resolve (base path)
  "PATH made absolute against BASE, with `.` and `..` resolved.

`path.resolve(base, path)`: an absolute PATH ignores BASE, and the result is
normalized so two spellings of one directory compare equal."
  (eikonal.harness.util.home-paths:normalize-path
   (if (eikonal.harness.util.home-paths:absolute-path-p path)
       path
       (eikonal.harness.util.home-paths:join-path base path))))

(defun %basename (path)
  "PATH's last component, or PATH itself when it names a directory.

`path.basename` on a path with a trailing separator returns an empty string; this
port's callers only ever pass file paths."
  (let ((name (file-namestring (pathname path))))
    (if (string= name "") path name)))

(defun %dirname (path)
  "PATH's directory, without a trailing separator."
  (let ((name (namestring (uiop:pathname-directory-pathname (pathname path)))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun file-absent-p (path)
  "Return T when PATH names nothing.

Stands in for the original's `error.code === 'ENOENT'` test.  A file that exists
but cannot be read is not absent, which is what makes an unreadable layer a
reported misconfiguration rather than a missing one.  UIOP's FILE-EXISTS-P answers
NIL for a directory, so a directory standing where a layer file belongs would read
as absence; DIRECTORY-EXISTS-P is asked as well, and the directory is then present
and fails loud when the layer is read."
  (and (not (uiop:file-exists-p path))
       (not (uiop:directory-exists-p path))))

;;; ---------------------------------------------------------------------------
;;; Reading data
;;; ---------------------------------------------------------------------------

(defun read-data-text (text)
  "Read TEXT as configuration data and return the form it holds.

The scope package is bound, so a name without a prefix interns where a
configuration expression's scope is, and `*read-eval*` is off, so a `#.` is
refused rather than run.  `:EOF` comes back for a file holding no form at all.

A second form after the first is a failure rather than ignored: a data file holds
exactly one expression, and dropping a later one would silently drop a layer.
Trailing whitespace and comments are not a second form, so they are allowed."
  (let ((*package* (find-package '#:cordis-loader/config))
        (*read-eval* nil))
    (multiple-value-bind (form position) (read-from-string text nil :eof)
      (when (and (not (eq form :eof))
                 (not (eq (read-from-string text nil :eof :start position) :eof)))
        (error 'simple-error
               :format-control "data text holds more than one form"
               :format-arguments '()))
      form)))

(defun read-data-file (bin-name label path)
  "Read PATH as configuration data, a list of rows.

BIN-NAME and LABEL name the file in a diagnostic, the way the original's
`failed to read ${label} ${file}` does.  A file that cannot be read, or whose
text is not readable as data, signals: a configuration that cannot be parsed is a
misconfiguration, never a layer to skip."
  (let ((text (handler-case (uiop:read-file-string path)
                (error (condition)
                  (error 'file-read-error
                         :bin-name bin-name :label label :file path
                         :cause condition)))))
    (handler-case (read-data-text text)
      (error (condition)
        (error 'file-parse-error
               :bin-name bin-name :label label :file path
               :cause condition)))))
