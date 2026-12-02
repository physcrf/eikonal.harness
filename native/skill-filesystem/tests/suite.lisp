;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   The filesystem double is a CLOS service, not a monkey-patched class
;;;;     The original's `TestFileSystem extends FileSystem' overrides the same
;;;;     methods and toggles them through fields.  Here the fields are slots and
;;;;     the overrides are methods, which is the shape EIKONAL.HARNESS.FS.TOOL-STR-REPLACE-
;;;;     EDITOR's suite established.
;;;;   A scratch directory replaces `mkdtemp' plus `afterEach'
;;;;     Every fixture writes under one run-scoped directory that RUN-TESTS
;;;;     removes at the end; a fixture that asserts a missing root simply never
;;;;     creates it.
;;;;   A provider is reached synchronously
;;;;     The original awaits `ctx.skills.list()'; here the registry is
;;;;     synchronous, so a case reads the same catalog directly.
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `skill-filesystem'.  Here
;;;;     MOUNT-SKILL-FILESYSTEM constructs SKILL-FILESYSTEM-SERVICE from the
;;;;     instances the mount resolves with the compat bridge's HOST-SERVICE and
;;;;     provides nothing back to the tree: the provider registers itself into
;;;;     the skill registry and its `fs/observed' listener into the context, so a
;;;;     scoped mount behaves like the plugin's.  The one plugin-metadata case is
;;;;     replaced by a lifecycle case that registers and withdraws the provider.

(in-package #:eikonal.harness.native.skill-filesystem/tests)

(def-suite skill-filesystem-suite
  :description "The local filesystem skill provider: root precedence, frontmatter parsing, loading, and first-party invalidation.")

(in-suite skill-filesystem-suite)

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
  "Create a fresh directory under the temporary directory and answer its path.

The directory is created with MKDIR, whose EEXIST is the only way to be sure it is
new: a name left by an earlier interrupted run must not be reused, or a fixture's
first symbolic link would collide with the stale one."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/dsh-skill-filesystem-~6,'0x" base (incf *counter*))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symbolic link.

A fixture holds links pointing outside its own tree, and following one would
delete its target, so every entry is inspected with LSTAT first."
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

(defun write-text-file (path content)
  "Write CONTENT to PATH as UTF-8, creating parent directories."
  (ensure-directories-exist path)
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defun skill-file-text (name description &optional (body "Use the skill."))
  "One frontmatter document for NAME and DESCRIPTION."
  (format nil "---~%name: ~a~%description: ~a~%---~%~%~a~%" name description body))

(defun lines-text (lines)
  "LINES joined by newlines with a trailing newline.

Used where a block scalar's content is indented: `format''s own line continuation
would eat that indentation, so the lines are joined instead of being written into
a multi-line format string."
  (format nil "~{~a~^~%~}~%" lines))

(defun write-skill (root name description &optional (body "Use the skill."))
  "Create the directory bundle ROOT/NAME/SKILL.md and answer its directory."
  (let ((directory (join-path root name)))
    (write-text-file (join-path directory "SKILL.md")
                     (skill-file-text name description body))
    directory))

(defun write-flat-skill (root name description &optional (body "Flat body."))
  "Create the flat skill ROOT/NAME.md."
  (write-text-file (join-path root (format nil "~a.md" name))
                   (skill-file-text name description body)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-skill-registry (ctx &optional config)
  "Mount the native skill registry over CTX, as the tree's row does.

The record vocabulary and the provider protocol are shared with the legacy
package, so this fixture and the provider under test meet the same native
registry a consumer resolves under +SKILLS-SERVICE-NAME+."
  (values
   (eikonal.harness.test-support.skill-testkit:mount-native-skill
    ctx :configuration config)))

(defun skills-of (ctx)
  "The skill registry CTX provides, read by the name a consumer would use."
  (context-get ctx +skills-service-name+))

(defun backend-of (ctx)
  "The filesystem backend CTX provides."
  (context-get ctx +fs-service-name+))

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

The filesystem is the native service's one optional dependency, and absence is a
value here rather than a failed mount, which is the arm the provider's host
fallback exists for."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun warn-sink (ctx)
  "A warning sink writing through CTX's logger.

The provider takes the sink as a constructor argument instead of reading the
context's logger at each warning site, so this fixture is the composition's one
translation."
  (let ((logger (cordis:context-logger ctx)))
    (lambda (format-control &rest arguments)
      (cordis:logger-warn logger (apply #'format nil format-control arguments)))))

(defun skill-filesystem-services (ctx)
  "The instances the native skill filesystem provider is constructed from.

CTX is the context the registration lands in.  The skill registry is required;
the filesystem is optional; the listener capability and the warning sink come
from the surrounding host.  Reading them once here is what keeps the provider and
its `fs/observed' listener free of a context lookup."
  (list :skills (eikonal.harness.native.compat:host-service ctx +skills-service-name+)
        :fs (optional-host-service ctx +fs-service-name+)
        :on (eikonal.harness.native.compat:listener-capability ctx)
        :warn (warn-sink ctx)))

(defun mount-skill-filesystem (ctx &optional config)
  "Mount the native provider over CTX's services, as the tree's row does.

The bridge constructs the service from the instances SKILL-FILESYSTEM-SERVICES
reads and provides nothing to the surrounding tree: the provider registers itself
into the skill registry and its listener into the context, so a scoped mount
behaves like the plugin's.  Answers the plugin's fiber, whose disposal stops the
service and withdraws the registrations.  A refused configuration is re-signalled
here, as PLUG does for a failed plugin load."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-skill-filesystem-service
                        :context ctx
                        :services (skill-filesystem-services ctx)
                        :configuration config))
                 :provide nil))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defun setup-local (home &optional config)
  "Mount the registry and the provider over HOME, answering the context.

CONFIG's members take precedence over the two home roots this fixture states, so
a case can override either."
  (let ((ctx (make-context)))
    (mount-skill-registry ctx)
    (mount-skill-filesystem
     ctx
     (append config
             (list :dsh-home (join-path home ".dsh")
                   :agents-home (join-path home ".agents"))))
    ctx))

;;; ---------------------------------------------------------------------------
;;; Reading a catalog
;;; ---------------------------------------------------------------------------

(defun listed-names (ctx &optional options)
  "The names CTX's catalog lists for OPTIONS, in order."
  (map 'list #'skill-summary-name (skill-registry-list (skills-of ctx) options)))

(defun listed (ctx name &optional options)
  "NAME's summary in CTX's catalog for OPTIONS, or NIL."
  (find name (skill-registry-list (skills-of ctx) options)
        :key #'skill-summary-name :test #'string=))

(defun snapshot-of (ctx &optional options)
  "The catalog snapshot for OPTIONS, as (VALUES NAMES COMPLETE)."
  (let ((snapshot (skill-registry-snapshot (skills-of ctx) options)))
    (values (map 'list #'skill-summary-name (skill-catalog-snapshot-skills snapshot))
            (skill-catalog-snapshot-complete snapshot))))

(defun loaded (ctx name &optional options)
  "NAME's loaded definition for OPTIONS, or NIL."
  (skill-registry-get (skills-of ctx) name options))

(defun signals-condition (thunk)
  "Call THUNK and answer the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; A filesystem double
;;; ---------------------------------------------------------------------------

(defun %absent-errno-p (errno)
  "Whether ERRNO means the path, or a parent segment, is not there."
  (or (eql errno sb-posix:enoent) (eql errno sb-posix:enotdir)))

(defun %host-info (path)
  "PATH's followed metadata in the seam's shape, or NIL when it is absent."
  (let ((info (probe path)))
    (when info
      (list :version (path-info-version info)
            :type (path-info-type info)
            :size (path-info-size info)))))

(defun %host-path-info (path)
  "PATH's unfollowed metadata, or NIL when it is absent."
  (let ((info (probe-no-follow path)))
    (when info
      (list :version (path-info-version info)
            :type (path-info-type info)
            :size (path-info-size info)))))

(defun %host-list (path)
  "PATH's direct children as the seam's entry vector, sorted by name."
  (map 'vector
       (lambda (name)
         (let* ((child (join-path path name))
                (info (handler-case (probe child) (error () nil))))
           (list :name name
                 :type (if info (path-info-type info) :other)
                 :target (list :target-key child :display-path child)
                 :version "test")))
       (sort (directory-entry-names path) #'string<)))

(defclass test-file-system (file-system)
    ((fail-resolve-paths :initform (make-hash-table :test #'equal)
                         :reader test-fail-resolve-paths)
     (error-resolve-paths :initform (make-hash-table :test #'equal)
                          :reader test-error-resolve-paths)
     (fail-stat-paths :initform (make-hash-table :test #'equal)
                      :reader test-fail-stat-paths)
     (error-stat-paths :initform (make-hash-table :test #'equal)
                       :reader test-error-stat-paths)
     (fail-list-dir-paths :initform (make-hash-table :test #'equal)
                          :reader test-fail-list-dir-paths)
     (error-read-paths :initform (make-hash-table :test #'equal)
                       :reader test-error-read-paths)
     (missing-read-paths :initform (make-hash-table :test #'equal)
                         :reader test-missing-read-paths)
     (stat-overrides :initform (make-hash-table :test #'equal)
                     :reader test-stat-overrides)
     (stat-signals :initform '() :accessor test-stat-signals)
     (read-text-signals :initform '() :accessor test-read-text-signals)
     (read-text-override :initform nil :accessor test-read-text-override)
     (list-dir-calls :initform 0 :accessor test-list-dir-calls)
     (realpath-resolve :initform nil :accessor test-realpath-resolve))
  (:documentation
   "The abstract filesystem with the failures the provider cases need to inject.

Every injected failure is a member of a set, so a case turns one on, observes how
discovery reads it, and turns it off again without remounting the plugin.

The class is a native service through its FILE-SYSTEM parent: a fixture
constructs it with :NAME and mounts it through the compat adapter's testkit,
which provides it under +FS-SERVICE-NAME+.  The source's `cordis:defservice' is
what that adapter replaces."))

(defmethod file-system-resolve ((filesystem test-file-system) path &key cwd signal)
  (declare (ignore cwd signal))
  (cond ((gethash path (test-fail-resolve-paths filesystem))
         (error (make-fs-error "resolve failed" +fs-not-found-code+)))
        ((gethash path (test-error-resolve-paths filesystem))
         (error "resolve temporarily failed"))
        ((test-realpath-resolve filesystem)
         (list :target-key (local-target-target-key (resolve-local-target "/" path))
               :display-path path))
        (t (list :target-key path :display-path path))))

(defmethod file-system-process-path ((filesystem test-file-system) target)
  (declare (ignore filesystem))
  (fs-target-target-key target))

(defmethod file-system-file-url ((filesystem test-file-system) target)
  (declare (ignore filesystem))
  (format nil "file://~a" (fs-target-target-key target)))

(defmethod file-system-stat ((filesystem test-file-system) target &optional signal)
  (push signal (test-stat-signals filesystem))
  (let ((path (fs-target-display-path target)))
    (cond ((gethash path (test-fail-stat-paths filesystem))
           (error (make-fs-error "stat failed" +fs-not-found-code+)))
          ((gethash path (test-error-stat-paths filesystem))
           (error "stat temporarily failed"))
          (t (multiple-value-bind (value present) (gethash path (test-stat-overrides filesystem))
               (if present value (%host-info path)))))))

(defmethod file-system-lstat ((filesystem test-file-system) path &key cwd signal)
  (declare (ignore cwd signal))
  (%host-path-info path))

(defmethod file-system-read-text ((filesystem test-file-system) target &optional signal)
  (push signal (test-read-text-signals filesystem))
  (let ((path (fs-target-display-path target))
        (override (test-read-text-override filesystem)))
    (cond (override (funcall override target signal))
          ((gethash path (test-missing-read-paths filesystem))
           (error (make-fs-error "read failed" +fs-not-found-code+)))
          ((gethash path (test-error-read-paths filesystem))
           (error "read temporarily failed"))
          (t (read-whole-text (list :display-path path :target-key path) signal)))))

(defmethod file-system-list-dir ((filesystem test-file-system) target &optional signal)
  (declare (ignore signal))
  (incf (test-list-dir-calls filesystem))
  (let ((path (fs-target-display-path target)))
    (when (gethash path (test-fail-list-dir-paths filesystem))
      (error "list temporarily failed"))
    (handler-case
        (%host-list path)
      (sb-posix:syscall-error (condition)
        (if (%absent-errno-p (sb-posix:syscall-errno condition))
            (error (make-fs-error (format nil "cannot list \"~a\": not found" path)
                                  +fs-not-found-code+))
            (error condition))))))

;;; ---------------------------------------------------------------------------
;;; Mounting the fixture
;;; ---------------------------------------------------------------------------

(defun mount-test-file-system (ctx)
  "Mount a fresh TEST-FILE-SYSTEM under CTX's `fs' key and answer it.

The instance is a native service with an explicit :NAME, which the adapter's
`:provide' alist maps onto +FS-SERVICE-NAME+, the key the provider resolves."
  (let ((filesystem (make-instance 'test-file-system :name :test-file-system)))
    (eikonal.harness.test-support.fs-testkit:mount-native-fs ctx filesystem)
    filesystem))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite, remove the scratch directories, and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let ((results (run 'skill-filesystem-suite)))
    (dolist (directory *scratch-dirs*)
      (ignore-errors (remove-tree directory)))
    (setf *scratch-dirs* '())
    (let ((passed (results-status results)))
      (explain! results)
      (format t "~&~:[FAILED~;PASSED~]: Harness local filesystem skill provider Common Lisp port~%"
              passed)
      (unless passed
        (error "The harness local filesystem skill provider test suite failed."))
      passed)))
