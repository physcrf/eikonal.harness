;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry this file.  The first is the scratch directories every
;;;; port uses.  The second is a recording filesystem: the local backend with its
;;;; metadata, read routing, and mutation intents observable, which is what the
;;;; original's in-memory `FakeFs' provided — the port prefers the real backend so
;;;; the assertions also cover the world the tool actually wrote.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `tool-fs'.  Here MOUNT-TOOL-FS
;;;;     constructs TOOL-FS-SERVICE from the instances the mount resolves with the
;;;;     compat bridge's HOST-SERVICE and provides nothing back to the tree: the
;;;;     tools register themselves into the tool registry and their guidance into
;;;;     the prompt registry, so a scoped mount behaves like the plugin's.  The
;;;;     attachment store, sandbox-policy resolver, approval service, and llm
;;;;     runtime are optional instances, resolved best-effort because some
;;;;     deployments mount none of them.

(in-package #:eikonal.harness.native.tool-fs/tests)

(def-suite fs-suite
  :description "The filesystem tool suite: the read window and envelope, the contextual diff, the guarded-mutation diagnostics, the four tools, the conditional read_image composition, and the real-backend integration.")

(in-suite fs-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a canonical JSON array
would never match a literal one; EQUALP would, but it is case-insensitive on
strings.  This compares vectors element-wise and conses pairwise, in order, and
falls back to EQUAL for atoms."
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

(defun make-scratch-dir (&optional (prefix "dsh-tool-fs-"))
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
  "Write CONTENT to PATH as UTF-8, creating no parent directories."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defun write-bytes (path octets)
  "Write OCTETS to PATH as raw bytes."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :element-type '(unsigned-byte 8))
    (write-sequence octets stream))
  path)

(defun read-text-file (path)
  "Read PATH as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

;;; ---------------------------------------------------------------------------
;;; The recording filesystem
;;; ---------------------------------------------------------------------------

(defclass recording-file-system (local-file-system)
  ((stat-count :initform 0 :accessor %stat-count)
   (read-count :initform 0 :accessor %read-count)
   (stream-count :initform 0 :accessor %stream-count)
   (write-intents :initform '() :accessor %write-intents)
   (edit-intents :initform '() :accessor %edit-intents)
   (stat-override :initform nil :accessor %stat-override)
   (write-failure :initform nil :accessor %write-failure)
   (reject-with :initform nil :accessor %reject-with)
   (deny-writes :initform nil :accessor %deny-writes)
   (policy-log :initform '() :accessor %policy-log)
   (sandbox-mode-value :initform nil :accessor %sandbox-mode-value))
  (:documentation
   "The local backend with its metadata, read routing, and mutation intents
observable, plus the two stubs a case needs (a reported type, a failing write).

The source fixture mounted this as a Cordis plugin that inherited the ported local
service's config validator.  It is a plain subclass of the native backend here,
constructed from the row's configuration and mounted through the compat adapter,
so its inherited INITIALIZE-INSTANCE still validates the configuration."))

(defmethod file-system-sandbox-mode ((filesystem recording-file-system))
  (%sandbox-mode-value filesystem))

(defmethod file-system-stat ((filesystem recording-file-system) target &optional signal)
  (incf (%stat-count filesystem))
  (or (%stat-override filesystem)
      (call-next-method filesystem target signal)))

(defmethod file-system-read-text ((filesystem recording-file-system) target &optional signal)
  (incf (%read-count filesystem))
  (call-next-method filesystem target signal))

(defmethod file-system-stream-text ((filesystem recording-file-system) target &optional signal)
  (incf (%stream-count filesystem))
  (call-next-method filesystem target signal))

(defmethod file-system-write-text ((filesystem recording-file-system) target content
                                   &optional expected signal sandbox-policy)
  (setf (%write-intents filesystem) (append (%write-intents filesystem) (list expected)))
  (setf (%policy-log filesystem) (append (%policy-log filesystem) (list sandbox-policy)))
  (when (%write-failure filesystem)
    (error "backend write failed"))
  (when (%reject-with filesystem)
    (error (%reject-with filesystem)))
  (when (%deny-writes filesystem)
    (error (make-fs-error (sandbox-denial-marker :read-only) +fs-sandbox-denied-code+)))
  (call-next-method filesystem target content expected signal sandbox-policy))

(defmethod file-system-edit-text ((filesystem recording-file-system) target edit
                                  &optional expected signal sandbox-policy)
  (setf (%edit-intents filesystem) (append (%edit-intents filesystem) (list expected)))
  (when (%write-failure filesystem)
    (error "backend write failed"))
  (call-next-method filesystem target edit expected signal sandbox-policy))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (cordis:context-plugin ctx plugin config)
                   (cordis:context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defun mount-native-working-directory (ctx)
  "Mount the native working-directory service under the tree's consumer key.

The filesystem, projection registry, and prompt registry are read from CTX; the
compat adapter publishes the instance under +WORKING-DIRECTORY-SERVICE-NAME+,
which is the key the tool layers resolve.  The warning sink is inert here because
no case exercises a notice failure."
  (let ((service
          (make-working-directory-service
           :context ctx
           :filesystem (eikonal.harness.native.compat:host-service ctx +fs-service-name+)
           :projections (eikonal.harness.native.compat:host-service
                         ctx +session-projections-service-name+)
           :prompts (eikonal.harness.native.compat:host-service
                     ctx +system-prompt-service-name+)
           :warn (lambda (control &rest arguments)
                   (declare (ignore control arguments))
                   nil)
           :configuration nil)))
    (let ((fiber
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list service)
                   :provide (list (cons :working-directory-service
                                        +working-directory-service-name+))))))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber))
      service)))

(defun mount-local-backend (ctx &key cwd recording)
  "Mount the native local backend (or its RECORDING subclass) over CTX.

The source fixture loaded the local service as a Cordis plugin with a `:cwd'
config.  The native backend is a native service now: construct it from the row's
configuration with an explicit :NAME, then mount it through the compat adapter's
`:PROVIDE' mapping so the consumer key answers the same instance.  Answers the
compat fiber."
  (nth-value
   1
   (eikonal.harness.test-support.fs-testkit:mount-native-fs
    ctx
    (if recording
        (make-instance 'recording-file-system
                       :name :recording-file-system
                       :configuration (list :cwd cwd))
        (make-local-file-system :name :fs-local-test
                                :configuration (list :cwd cwd))))))

(defun mount-native-approval (ctx)
  "Mount the native approval service over CTX under the consumer key.

The approval service owns the `approvalState' projection unit, so the fixture
mounts the registry first; its configuration is schemaless, which the service
admits and defaults to `:ASK'."
  (let* ((projections
           (eikonal.harness.native.compat:host-service
            ctx
            eikonal.harness.native.session-projection:+session-projections-service-name+))
         (service (make-approval-service
                   :context ctx :projections projections :configuration nil)))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list service)
           :provide (list (cons :approval-service +approval-service-name+))))))

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (cordis:context-get ctx +tool-runtime-service-name+))

(defun backend-of (ctx)
  "The filesystem backend CTX provides."
  (cordis:context-get ctx +fs-service-name+))

(defvar *agent-counter* 0
  "Makes every owner id this run mints distinct.")

(defclass test-agent (agent) ()
  (:documentation "A live agent over one detached session."))

(defun make-owner (&optional cwd)
  "A detached agent over a real session whose cwd is CWD."
  (let* ((id (format nil "tool-fs-owner-~d" (incf *agent-counter*)))
         (header (list* :version +session-format-version+ :id id :created-at 0
                        :is-seeded nil
                        (when cwd (list :cwd cwd))))
         (session (session-create id :header header)))
    (make-instance 'test-agent :id id :session session :ctx nil :inbox nil)))

(defun make-test-session ()
  "A detached session with no cwd, the shape a non-agent caller's owner is."
  (let ((id (format nil "tool-fs-session-~d" (incf *agent-counter*))))
    (session-create id
                    :header (list :version +session-format-version+ :id id
                                  :created-at 0 :is-seeded nil))))

(defun boot (&key config fs-policy (sandbox-mode nil) (workspace-root nil)
                  (stat-override nil) (write-failure nil) (reject-with nil)
                  (deny-writes nil) (working-directory t)
                  (backend-sandbox-mode nil) (approval nil) (recording t))
  "Mount the services the suite runs inside, and answer the deployment record.

Answers a plist of `:CTX', `:FIBER', and `:ROOT'."
  (let* ((root (make-scratch-dir))
         (ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.agent-loop-testkit:mount-native-executor ctx)
    (if recording
        (mount-local-backend ctx :cwd root :recording t)
        (mount-local-backend ctx :cwd root))
    (when recording
      (let ((fs (backend-of ctx)))
        (setf (%stat-override fs) stat-override
              (%write-failure fs) write-failure
              (%reject-with fs) reject-with
              (%deny-writes fs) deny-writes
              (%sandbox-mode-value fs) backend-sandbox-mode)))
    (when (or working-directory sandbox-mode approval)
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx))
    (when working-directory
      (mount-native-working-directory ctx))
    (when sandbox-mode
      (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
       ctx (list :mode sandbox-mode :workspace-root (or workspace-root root))))
    (when approval
      (mount-native-approval ctx))
    (when fs-policy
      (mount-native-gate ctx))
    (list :ctx ctx :root root :fiber (mount-tool-fs ctx config))))

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  The optional members of the native service's plist — the attachment
store, the sandbox-policy resolver, the approval service, and the llm runtime —
are absent in some deployments, and absence is a value here rather than a failed
mount."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun tool-fs-services (ctx)
  "The service instances the native filesystem tools are constructed from.

CTX is the context the registrations land in.  The tool registry, the prompt
registry, the filesystem, the working-directory service, and the optional
attachment store, sandbox-policy resolver, approval service, and llm runtime are
read once here, which is what keeps every tool body free of a context lookup.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :tools (service +tool-runtime-service-name+)
          :prompts (service +system-prompt-service-name+)
          :fs (service +fs-service-name+)
          :working-directory (service +working-directory-service-name+)
          :attachments (optional-host-service ctx +attachments-service-name+)
          :sandbox-policy (optional-host-service ctx +sandbox-policy-service-name+)
          :approval (optional-host-service ctx +approval-service-name+)
          :llm (optional-host-service ctx 'llm))))

(defun mount-tool-fs (ctx &optional config)
  "Mount the native filesystem tools over CTX's services, as the tree's row does.

The bridge constructs the service from the instances TOOL-FS-SERVICES reads and
provides nothing to the surrounding tree: the tools register themselves into the
tool registry and their guidance into the prompt registry, so a scoped mount
behaves like the plugin's.  Answers the plugin's fiber, whose disposal stops
the service and withdraws the registrations.  A refused configuration is
re-signalled here, as PLUG does for a failed plugin load."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-tool-fs-service
                        :context ctx
                        :services (tool-fs-services ctx)
                        :configuration config))
                 :provide nil))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

;;; ---------------------------------------------------------------------------
;;; Calling and reading a result
;;; ---------------------------------------------------------------------------

(defun mount-native-gate (ctx)
  "Mount the observed-state gate as the native service.

FS-POLICY used to name the ported plugin; the gate now arrives as a service whose
listener capability is the host's, and its decisions are the same four events."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.fs-observation:make-fs-observation
                :on (eikonal.harness.native.compat:listener-capability ctx)))
         :provide nil)))

(defvar *call-counter* 0
  "Makes every call id this run mints distinct.")

(defun call (ctx name args &key agent signal)
  "Execute NAME through CTX's registry and answer the final result."
  (incf *call-counter*)
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id (format nil "tool-fs-~d" *call-counter*)
                 :name name
                 :arguments args
                 :signal (or signal (make-abort-signal)))
           (when agent (list :agent agent)))))

(defun text (result)
  "RESULT's text blocks joined, the model-facing content."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

(defun error-code (result)
  "The stable code a failed RESULT carries, or NIL."
  (getf (getf (getf result :error) :info) :code))

(defun error-name (result)
  "The condition name a failed RESULT carries, or NIL."
  (getf (getf (getf result :error) :info) :name))

(defun schema-of (ctx name)
  "The model-facing schema CTX registers under NAME, or NIL."
  (find name (tool-runtime-schemas (registry-of ctx))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun schema-names (ctx)
  "The registered tool names, in view order."
  (map 'list (lambda (schema) (getf schema :name)) (tool-runtime-schemas (registry-of ctx))))

(defun definition-of (ctx name)
  "The registered definition CTX holds under NAME, or NIL."
  (tool-runtime-get (registry-of ctx) name))

(defun keys-of (plist)
  "The wire keys of PLIST, as strings."
  (loop for (key) on plist by #'cddr collect key))

(defun field (object key)
  "KEY's value in the wire OBJECT, or NIL when absent."
  (json-object-field object key))

(defun one-of-types (property)
  "The `type' of every `oneOf' arm of a compiled PROPERTY, in order."
  (map 'list (lambda (arm) (json-object-field arm "type"))
       (json-object-field property "oneOf")))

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
         (let ((results (run 'fs-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness filesystem tool suite Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness filesystem tool suite test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
