;;;; include.lisp --- a loader subtree backed by a configuration file
;;;;
;;;; Port of vendor/include/src/index.ts.  An include is an ENTRY-TREE, so it owns
;;;; its own root group and its own entries, and it is an ENTRY-CARRIER, so the
;;;; loader leaves its config literal; see cordis-loader's `internal/config` hook.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The file is Lisp data
;;;;     The original reads YAML or JSON and hands the same dialect to `dsh
;;;;     --dump-config`.  A configuration here is a Lisp data file, read in the
;;;;     scope package configuration expressions are evaluated in and never
;;;;     loaded, so an `(:expr FORM)` node stays data until the row that owns it is
;;;;     activated.  `.lisp` is therefore the one extension this port accepts.
;;;;
;;;;   Writing is synchronous
;;;;     The original schedules a write for the next tick, queues overlapping
;;;;     writes, and retries a rename that failed with a Windows sharing violation.
;;;;     This port writes when it is asked to and renames once.
;;;;
;;;;   There is no file watcher
;;;;     `refresh` is public here as it is upstream, but nothing calls it: the
;;;;     original's only caller is the hot-module-replacement plugin, which this
;;;;     port does not have.
;;;;
;;;;   There is no base URL
;;;;     The original chains `baseUrl` through contexts to resolve a nested
;;;;     include's path.  A port context carries none, so an include reads the
;;;;     enclosing tree and the loader's own `:base-url` instead.
;;;;
;;;;   The patch lists are still shared with tooling
;;;;     APPLY-ENTRY-PATCHES is exported for the same reason the original exports
;;;;     its own: so a dump of a configuration cannot drift from what boots.

(in-package #:cordis-include)

(defparameter +include-extension+ "lisp"
  "Extension a configuration file must carry.

The original accepts `.json`, `.yaml`, and `.yml`; this port reads and writes Lisp
data, so that is the one it knows.")

;;; ---------------------------------------------------------------------------
;;; Where the file is
;;; ---------------------------------------------------------------------------

(defun %base-directory (ctx)
  "The directory a relative include path resolves against.

The original chains a base URL through the context: the loader's own configuration
sets the root and each include sets its own — the directory of the file it read —
for the includes below it.  A port context carries no base URL, so the enclosing
tree and the loader's own `:base-url` are read instead."
  (let* ((entry (fiber-entry (cordis:context-fiber ctx)))
         (tree (and entry (entry-group-tree (entry-parent entry)))))
    (if (typep tree 'include)
        (include-directory tree)
        (let ((base (getf (loader-config (cordis:context-get ctx 'loader)) :base-url)))
          (or (and base (uiop:ensure-directory-pathname base))
              (uiop:getcwd))))))

(defun %resolve-path (include path)
  "INCLUDE's file as a namestring, resolved against the directory its path is read from."
  (unless path
    (error "an include needs a :path"))
  (namestring (merge-pathnames (pathname path)
                               (%base-directory (entry-tree-ctx include)))))

(defun %check-extension (include)
  "Refuse a file whose extension this port cannot read and write."
  (let ((type (pathname-type (pathname (include-filename include)))))
    (unless (and type (string-equal type +include-extension+))
      (error "extension ~s is not supported; a configuration file is Lisp data (~s)"
             type +include-extension+))))

(defun %enable-logs (ctx config)
  "The logging setting CONFIG asks for, or the enclosing tree's.

The original falls back to `ctx.fiber.entry?.parent.tree.enableLogs`, which is what
makes a nested include follow the outer one unless it says otherwise.  A plist
cannot tell an explicit NIL from an absent key, so a stated value wins here."
  (or (getf config :enable-logs)
      (let* ((entry (fiber-entry (cordis:context-fiber ctx)))
             (tree (and entry (entry-group-tree (entry-parent entry)))))
        (and tree (entry-tree-enable-logs tree) t))))

;;; ---------------------------------------------------------------------------
;;; Reading and writing
;;; ---------------------------------------------------------------------------

(defun %parse (include content)
  "Read CONTENT as a configuration file and return its entry list.

The file is data, never code: it is read in the scope package with `*read-eval*`
off, so a `#.` would be refused rather than run.  The original refuses anything that
is not an array; a plist is a list here as well, so what is required is a list whose
elements are rows, which is also what an empty file fails."
  (let* ((*package* (find-package '#:cordis-loader/config))
         (*read-eval* nil)
         (data (read-from-string content nil :eof)))
    (unless (and (listp data) (every #'consp data))
      (error "config file must be a top-level list of entries: ~a"
             (include-filename include)))
    data))

(defun %serialize (data)
  "Render DATA as the configuration file this port reads back.

The scope package is bound while printing, so an expression prints as
`(:EXPR (ENV \"X\"))` rather than with a package prefix on every name."
  (let ((*package* (find-package '#:cordis-loader/config))
        (*print-pretty* t))
    (with-output-to-string (stream)
      (prin1 data stream)
      (terpri stream))))

(defun %check-access (include)
  "Mark INCLUDE readonly when its file cannot be written.

The original asks the operating system with `access(W_OK)`.  A Common Lisp has no
such call in the standard, so the file is opened for append and closed again, which
neither creates nor truncates it.

The open is written out rather than spelled as WITH-OPEN-FILE, because that macro
runs its body and returns the body's value even when the open returned NIL, so it
cannot tell a refusal from an absent file.  A refusal signals rather than returning
NIL, and an absent file is not writable either, so both mark the include."
  (handler-case
      (let ((stream (open (include-filename include)
                          :direction :output
                          :if-exists :append
                          :if-does-not-exist nil)))
        (if stream
            (close stream)
            (setf (include-readonly include) t)))
    (file-error ()
      (setf (include-readonly include) t)))
  nil)

(defun include-read (include &optional forced)
  "Read INCLUDE's file, returning T when its content changed.

Content and data commit only on success, so an edit that is later reverted to the
last good content correctly reads as unchanged."
  (let ((content (uiop:read-file-string (include-filename include))))
    (when (and (not forced) (equal content (include-content include)))
      (return-from include-read nil))
    (let ((data (%parse include content)))
      (setf (include-content include) content
            (include-data include) data)
      (%check-access include)
      t)))

(defun %write-file (include data)
  "Write DATA to INCLUDE's file through a temporary file.

The original retries the rename on the sharing violations Windows raises; a single
rename is what a POSIX filesystem needs."
  (when (include-readonly include)
    (error "cannot overwrite readonly config: ~a" (include-filename include)))
  (let ((content (%serialize data))
        (temporary (concatenate 'string (include-filename include) ".tmp")))
    (setf (include-content include) content)
    (with-open-file (stream temporary :direction :output :if-exists :supersede
                                      :if-does-not-exist :create)
      (write-string content stream))
    (uiop:rename-file-overwriting-target temporary (include-filename include))))

(defun %log-warn (include control &rest arguments)
  "Report through the root's `loader` logger, which is where the original warns."
  (let* ((root (cordis:context-root (entry-tree-ctx include)))
         (logger (and (cordis:context-logger-service root)
                      (cordis:context-logger root "loader"))))
    (when logger
      (apply #'cordis:logger-warn logger control arguments))))

(defun include-apply-patches (include data)
  "Return DATA with INCLUDE's configured patches applied.

A patch that matched nothing is reported through the loader's logger, which is the
sink the original passes down."
  (apply-entry-patches data (getf (include-config include) :patches)
                       (lambda (control &rest arguments)
                         (apply #'%log-warn include control arguments))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun %loader-of (include)
  "The loader service INCLUDE belongs to.

An include declares the dependency, so the service is available by the time it
activates; that is also what makes its rows resolve plugin names the way the loader
does."
  (cordis:context-get (entry-tree-ctx include) 'loader))

(defun %mount (include)
  "Read INCLUDE's file and mount the entries it holds.

A file that does not exist is written from the config's :initial list, and a missing
file without one is an error.  Every other failure propagates: an existing but
unreadable or invalid file must fail loud rather than be taken for an absent one and
overwritten."
  (let ((filename (include-filename include)))
    (if (uiop:file-exists-p filename)
        (include-read include)
        (let ((initial (getf (include-config include) :initial)))
          (unless initial
            (error "config file not found: ~a" filename))
          (%write-file include initial)
          (include-read include t)))
    ;; The entries stop with the fiber that owns the include, so the config never
    ;; outlives the tree it was read into.
    (cordis:context-effect (entry-tree-ctx include)
                           (lambda () (lambda () (include-stop include)))
                           "include")
    (entry-group-update (entry-tree-root include)
                        (include-apply-patches include (include-data include)))))

(defun %observe-update (include)
  "Handle a new configuration of INCLUDE's own entry.

A configuration that still names the same file is applied in place and the fiber
restart is vetoed, because the children update rather than reload; the new config is
stored first, or the next refresh would re-apply the patch list it replaced.  A
configuration that names another file is left to the ordinary restart."
  (cordis:context-on
   (entry-tree-ctx include) 'internal/update
   (lambda (config no-save next)
     (declare (ignore no-save))
     (if (not (equal (getf config :path) (getf (include-config include) :path)))
         (funcall next)
         (progn
           (setf (include-config include) config)
           (handler-case
               (entry-group-update (entry-tree-root include)
                                   (include-apply-patches include
                                                          (include-data include)))
             (error (condition)
               (%log-warn include "config update at %C failed"
                          (include-filename include))
               (%log-warn include condition))))))))

;;; ---------------------------------------------------------------------------
;;; The tree
;;; ---------------------------------------------------------------------------

(defclass include (entry-tree entry-carrier)
  ((config :initarg :config :initform '() :accessor include-config)
   (filename :initform nil :accessor include-filename)
   (directory :initform nil :accessor include-directory)
   (readonly :initform nil :accessor include-readonly)
   (content :initform nil :accessor include-content)
   (data :initform nil :accessor include-data))
  (:documentation
   "A loader subtree backed by a configuration file.

CONFIG is the original's own: :path, an :initial entry list written when the file
does not exist, :patches applied after reading, and :enable-logs for the subtree.
DATA is the parsed file, kept so a config update can re-apply its patches without
reading again, and CONTENT is what was parsed, which is how an unchanged file is
told apart from an edited one."))

(defun include-p (value)
  "Return T when VALUE is an include."
  (typep value 'include))

(defun make-include (ctx config)
  "Create an include over CTX for CONFIG."
  (make-instance 'include :ctx ctx :config config))

(defmethod initialize-instance :after ((include include) &key)
  "Resolve the file, install the update hook, and mount the entries.

ENTRY-TREE's own :after has already created the tree's context and root group, so
both are ready to be read here."
  (let* ((config (include-config include))
         (ctx (entry-tree-ctx include)))
    (setf (include-filename include) (%resolve-path include (getf config :path)))
    ;; A nested include reads its own path against the file that names it, which is
    ;; the chain the original keeps in `baseUrl`.
    (setf (include-directory include)
          (uiop:pathname-directory-pathname (pathname (include-filename include))))
    (%check-extension include)
    (setf (entry-tree-enable-logs include) (%enable-logs ctx config))
    (%observe-update include)
    (%mount include)))

(defun include-refresh (include)
  "Re-read INCLUDE's file and refresh its entries when the content changed.

An unreadable or unparsable file is reported and the running tree is kept: a reload
of a live program must never take it down."
  (handler-case
      (when (include-read include)
        (entry-group-update (entry-tree-root include)
                            (include-apply-patches include (include-data include))))
    (error (condition)
      (%log-warn include "config reload at %C failed; keeping the running tree"
                 (include-filename include))
      (%log-warn include condition)))
  nil)

(defun include-stop (include)
  "Stop every entry INCLUDE holds, keeping its config.

The original flushes a pending write around the stop; a port write is synchronous,
so there is never one pending."
  (entry-group-stop (entry-tree-root include)))

(defmethod entry-tree-persist ((tree include))
  "Write INCLUDE's entries out.

The original schedules the write for the next tick and announces
`loader/config-update`; the port writes at once and announces the same event, which
is what a host watching the tree listens for."
  (cordis:context-emit (entry-tree-ctx tree) 'loader/config-update)
  (%write-file tree (entry-group-data (entry-tree-root tree))))

(defmethod entry-tree-import ((tree include) name &optional outer-stack)
  "Resolve NAME the way the loader that owns TREE does.

The original's include inherits the loader's own import, which reaches the loader
service through its context; the port asks that service directly."
  (entry-tree-import (%loader-of tree) name outer-stack))

(defmethod entry-tree-show-log ((tree include) entry type)
  (entry-tree-show-log (%loader-of tree) entry type))

(cordis:register-plugin 'include
                        (cordis:make-plugin-spec
                         :name "include"
                         :callback (find-class 'include)
                         :invoke (lambda (ctx config) (make-include ctx config))
                         :inject '(loader)))
