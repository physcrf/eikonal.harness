;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixtures are the scratch directories every port uses, a deployment that
;;;; mounts the local backend (or a test backend that can stub one primitive),
;;;; and detached agents over real sessions.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `tool-str-replace-editor'.  Here
;;;;     MOUNT-TOOL-STR-REPLACE-EDITOR constructs
;;;;     TOOL-STR-REPLACE-EDITOR-SERVICE from the instances the mount resolves
;;;;     with the compat bridge's HOST-SERVICE and provides nothing back to the
;;;;     tree: the tool registers itself into the tool registry, so a scoped
;;;;     mount behaves like the plugin's.  The sandbox-policy resolver is an
;;;;     optional instance, resolved best-effort because a non-confining
;;;;     deployment mounts none.

(in-package #:eikonal.harness.native.tool-str-replace-editor/tests)

(def-suite editor-suite
  :description "The model-facing str_replace_editor tool: its schema, its four commands, and its read-before-edit and sandbox fences.")

(in-suite editor-suite)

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

(defun %suffix ()
  "Six hexadecimal characters, enough to keep one run's scratch names apart."
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-tool-str-replace-editor-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

(defun write-text-file (path content)
  "Write CONTENT to PATH, creating parent directories."
  (ensure-directories-exist path)
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defun read-text-file (path)
  "Read PATH as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

;;; ---------------------------------------------------------------------------
;;; A test backend
;;; ---------------------------------------------------------------------------
;;; The two cases that need a primitive stubbed — a non-file `stat', a failing
;;; write, and a confining write — subclass the local backend and override the
;;; one method each, which is what the original's monkey-patching achieves.

(cordis:defservice test-file-system (local-file-system)
    ((stat-override :initform nil :accessor test-stat-override)
     (write-failure :initform nil :accessor test-write-failure)
     (deny-writes :initform nil :accessor test-deny-writes)
     (policy-log :initform '() :accessor test-policy-log)
     (list-override :initform nil :accessor test-list-override)
     (sandbox-mode-value :initform nil :accessor test-sandbox-mode-value))
  :config #'eikonal.harness.fs.fs-local:validate-config
  :documentation
  "The local backend with its metadata, write, and sandbox-mode answers stubable.")

(defmethod file-system-sandbox-mode ((filesystem test-file-system))
  (test-sandbox-mode-value filesystem))

(defmethod file-system-stat ((filesystem test-file-system) target &optional signal)
  (or (test-stat-override filesystem) (call-next-method filesystem target signal)))

(defmethod file-system-write-text ((filesystem test-file-system) target content
                                   &optional expected signal sandbox-policy)
  (when (test-write-failure filesystem)
    (error "backend write failed"))
  (when (test-deny-writes filesystem)
    (push sandbox-policy (test-policy-log filesystem))
    (error (make-fs-error (sandbox-denial-marker :read-only) +fs-sandbox-denied-code+)))
  (call-next-method filesystem target content expected signal sandbox-policy))

(defmethod file-system-list-dir ((filesystem test-file-system) target &optional signal)
  (let ((override (test-list-override filesystem)))
    (if override
        (funcall override filesystem target signal (lambda () (call-next-method)))
        (call-next-method))))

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

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (context-get ctx +tool-runtime-service-name+))

(defun backend-of (ctx)
  "The filesystem backend CTX provides."
  (context-get ctx +fs-service-name+))

;;; ---------------------------------------------------------------------------
;;; Mounting the native service
;;; ---------------------------------------------------------------------------

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  The sandbox-policy resolver is the one optional member of the native
service's plist: the source resolved it per call and only when the mounted
filesystem confines, so a deployment without one keeps a non-confining
filesystem working."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun tool-str-replace-editor-services (ctx)
  "The service instances the native str_replace_editor tool is constructed from.

CTX is the context the registrations land in.  The tool registry and the
filesystem are required; the sandbox-policy resolver is optional, which is how
the source treated a root `context-get' that could answer nothing.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :tools (service +tool-runtime-service-name+)
          :fs (service +fs-service-name+)
          :sandbox-policy (optional-host-service ctx +sandbox-policy-service-name+))))

(defun mount-tool-str-replace-editor (ctx &optional config)
  "Mount the native str_replace_editor tool over CTX's services, as the tree's row does.

The bridge constructs the service from the instances
TOOL-STR-REPLACE-EDITOR-SERVICES reads and provides nothing to the surrounding
tree: the tool registers itself into the tool registry, so a scoped mount behaves
like the plugin's.  Answers the plugin's fiber, whose disposal stops the service
and withdraws the registration.  A refused configuration or composition is
re-signalled here, as PLUG does for a failed plugin load."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-tool-str-replace-editor-service
                        :context ctx
                        :services (tool-str-replace-editor-services ctx)
                        :configuration config))
                 :provide nil))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defvar *agent-counter* 0
  "Makes every owner id this run mints distinct.")

(defclass test-agent (agent) ()
  (:documentation "A live agent over one detached session."))

(defun make-owner (cwd)
  "A detached agent over a real session whose cwd is CWD."
  (let* ((id (format nil "str-replace-editor-owner-~d" (incf *agent-counter*)))
         (header (list :version +session-format-version+ :id id :created-at 0
                       :is-seeded nil :cwd cwd))
         (session (session-create id :header header)))
    (make-instance 'test-agent :id id :session session :ctx nil :inbox nil)))

(defun boot (&key config (backend 'local-file-system) (fs-policy nil) (sandbox-mode nil)
                  (stat-override nil) (write-failure nil) (deny-writes nil)
                  (file-system-sandbox-mode nil) (list-override nil))
  "Mount the services the tool runs inside, and answer the deployment record.

BACKEND is the filesystem plugin to mount; FS-POLICY mounts the observation
policy; SANDBOX-MODE mounts the shared sandbox-policy resolver and the session
projection it injects; the four stub keywords configure the test backend after it
is mounted."
  (let* ((root (make-scratch-dir))
         (ctx (make-context)))
    (plug ctx 'system-prompt)
    (plug ctx 'tool-runtime)
    (when (eq backend 'test-file-system)
      (plug ctx backend (list :cwd root))
      (let ((fs (backend-of ctx)))
        (setf (test-stat-override fs) stat-override
              (test-write-failure fs) write-failure
              (test-deny-writes fs) deny-writes
              (test-sandbox-mode-value fs) file-system-sandbox-mode
              (test-list-override fs) list-override)))
    (unless (eq backend 'test-file-system)
      (plug ctx backend (list :cwd root)))
    (when sandbox-mode
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
      (plug ctx 'sandbox-policy (list :mode sandbox-mode :workspace-root root)))
    (when fs-policy
      (mount-native-gate ctx))
    (let ((fiber (mount-tool-str-replace-editor ctx config)))
      (list :ctx ctx :root root :fiber fiber :owner (make-owner root)))))

(defun mount-native-gate (ctx)
  "Mount the observed-state gate as the native service (see TOOL-FS's tests)."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.fs-observation:make-fs-observation
                :on (eikonal.harness.native.compat:listener-capability ctx)))
         :provide nil)))

(defun owner-of (bench)
  (getf bench :owner))

(defun root-of (bench)
  (getf bench :root))

;;; ---------------------------------------------------------------------------
;;; Calling and reading a result
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0)

(defun call (ctx owner args &key (signal nil))
  "Execute `str_replace_editor' through CTX's registry and answer the final result."
  (incf *call-counter*)
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id (format nil "str-replace-editor-~d" *call-counter*)
                 :name +tool-name+
                 :arguments args
                 :signal (or signal (make-abort-signal)))
           (when owner (list :agent owner)))))

(defun text (result)
  "RESULT's text blocks joined, the model-facing content."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

(defun error-code (result)
  "The stable code a failed RESULT carries, or NIL."
  (getf (getf (getf result :error) :info) :code))

(defun schema-of (ctx name)
  "The model-facing schema CTX registers under NAME, or NIL."
  (find name (tool-runtime-schemas (registry-of ctx))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun schema-names (ctx)
  "The registered tool names, in view order."
  (map 'list (lambda (schema) (getf schema :name)) (tool-runtime-schemas (registry-of ctx))))

(defun keys-of (plist)
  "The wire keys of PLIST, as strings."
  (loop for (key) on plist by #'cddr collect key))

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a card's `:LOCATIONS' or
`:DIFFS' vector would never match a literal one; EQUALP would, but it is
case-insensitive on strings, which would let a model-facing text of the wrong case
pass.  This compares vectors element-wise and conses pairwise, in order, and falls
back to EQUAL."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun one-of-types (property)
  "The `type' of every `oneOf' arm of a compiled PROPERTY, in order."
  (map 'list (lambda (arm) (json-object-field arm "type"))
       (json-object-field property "oneOf")))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, and removes every scratch directory the run
created."
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (*call-counter* 0)
        (*agent-counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'editor-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness str_replace_editor Common Lisp port~%" passed)
           (unless passed
             (error "The harness str_replace_editor test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
