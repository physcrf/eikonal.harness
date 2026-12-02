;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry this file.  The first is the scripted subprocess provider
;;;; and its recording spill backend, which let every seam outcome be pinned
;;;; (spawn failure, truncated stdout, abort kills, signal kills, ripgrep exit
;;;; codes).  The second is the deployment: a context carrying the prompt
;;;; registry, the tool registry, the fake subprocess provider, and — optionally —
;;;; the fake spill backend and the native service under test.

(in-package #:eikonal.harness.native.tool-fs-search/tests)

(def-suite fs-search-suite
  :description "The filesystem discovery tools: the search core, the presentation layer, the two tool definitions, and the native service.")

(in-suite fs-search-suite)
(defun mount-native-executor (ctx)
  "Select native execution through the native service, as the tree's row does."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-executor:make-native-executor
                :registry (cordis:context-get
                           ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
         :provide nil)))


;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a canonical JSON array
would never match a literal one; EQUALP would, but it is case-insensitive on
strings, which would let a field name of the wrong case pass.  This compares
vectors element-wise and conses pairwise, in order, and falls back to EQUAL for
atoms."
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

(defun make-scratch-dir (&optional (prefix "dsh-fs-search-"))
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

(defun write-file-text (path text)
  "Write TEXT to PATH, creating no parent directories."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :external-format :utf-8)
    (write-string text stream))
  path)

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

(defun mount-fake-subprocess (ctx &optional (runtime (make-instance 'fake-subprocess-runtime
                                                                  :name :fake-subprocess-runtime)))
  "Mount the scripted provider over CTX, provided under the seam's key.

The source loaded it by plugin name; the native seam is a native service, so the
fixture mounts the instance through the compat adapter and maps its own service
name onto +SUBPROCESS-SERVICE-NAME+ — the key a consumer resolves."
  (eikonal.harness.test-support.subprocess-testkit:mount-native-subprocess ctx runtime))

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (cordis:context-get ctx +tool-runtime-service-name+))

(defun subprocess-of (ctx)
  "The subprocess provider CTX provides."
  (eikonal.harness.native.compat:host-service ctx +subprocess-service-name+))

(defun spill-of (ctx)
  "The deployment-wide spill backend, resolved under the seam's native key."
  (eikonal.harness.native.compat:host-service ctx +spill-store-service-name+))

;;; ---------------------------------------------------------------------------
;;; Mounting the native service
;;; ---------------------------------------------------------------------------

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  The spill store is the one optional member of the native service's
plist: the source resolved it per call, so a deployment without one keeps the
inline result."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun tool-fs-search-services (ctx)
  "The service instances the native discovery tools are constructed from.

CTX is the context the registrations land in.  The tool registry, the prompt
registry, and the subprocess provider are required; the spill store is optional,
which is how the source treated a `context-get' that could answer nothing.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs.  A required service
that is missing signals here, so a composition missing its subprocess provider
fails before the service registers anything."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :tools (service +tool-runtime-service-name+)
          :prompts (service +system-prompt-service-name+)
          :subprocess (service +subprocess-service-name+)
          :spill (optional-host-service ctx +spill-store-service-name+))))

(defun mount-tool-fs-search (ctx &optional config)
  "Mount the native discovery tools over CTX's services, as the tree's row does.

The bridge constructs the service from the instances TOOL-FS-SEARCH-SERVICES reads
and provides nothing to the surrounding tree: both tools register themselves into
the tool registry and their guidance into the prompt registry, so a scoped mount
behaves like the plugin's.  Answers the plugin's fiber, whose disposal stops the
service and withdraws the registrations.  A refused configuration or composition
is re-signalled here, as PLUG does for a failed plugin load."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-tool-fs-search-service
                        :context ctx
                        :services (tool-fs-search-services ctx)
                        :configuration config))
                 :provide nil))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

;;; ---------------------------------------------------------------------------
;;; Agents over real sessions
;;; ---------------------------------------------------------------------------

(defclass test-agent (agent) ()
  (:documentation
   "A live agent over one session, with the members this module never reads defaulted."))

(defun make-fake-agent (id &key cwd)
  "A detached agent carrying only the session identity a caller routes on."
  (let* ((header (list* :version +session-format-version+ :id id :created-at 0
                        :is-seeded nil
                        (when cwd (list :cwd cwd))))
         (session (session-create id :header header)))
    (make-instance 'test-agent :id id :session session :ctx nil :inbox nil)))

;;; ---------------------------------------------------------------------------
;;; The scripted subprocess provider
;;; ---------------------------------------------------------------------------

(defclass fake-reader (subprocess-output-reader)
  ((text :initarg :text :initform "" :reader fake-reader-text)
   (lossy :initarg :lossy :initform nil :reader fake-reader-lossy)
   (spill-path :initarg :spill-path :initform nil :reader fake-reader-spill-path)))

(defmethod subprocess-output-reader-read-from ((reader fake-reader) from-byte)
  (declare (ignore from-byte))
  (append (list :text (fake-reader-text reader)
                :next-offset 0
                :lossy (and (fake-reader-lossy reader) t))
          (let ((spill (fake-reader-spill-path reader)))
            (when spill (list :spill-path spill)))))

(defclass fake-handle (subprocess-handle)
  ((outcome :initarg :outcome :initform nil :accessor fake-handle-outcome)
   (failure :initarg :failure :initform nil :accessor fake-handle-failure)
   (settled :initform nil :accessor fake-handle-settled)
   (terminated :initform nil :accessor fake-handle-terminated))
  (:documentation
   "A scriptable handle: DONE settles with the scripted outcome or signals the
scripted failure, and the spec's abort signal marks it terminated."))

(defmethod subprocess-handle-done ((handle fake-handle))
  (setf (fake-handle-settled handle) t)
  (let ((failure (fake-handle-failure handle)))
    (if failure (error failure) (fake-handle-outcome handle))))

(defmethod subprocess-handle-terminate ((handle fake-handle))
  (setf (fake-handle-terminated handle) t)
  nil)

(defun run-result (stdout &key (exit-code 0) signal
                          stdout-lossy stdout-spill
                          (stderr "") stderr-lossy stderr-spill)
  "One scripted run over STDOUT; the keywords script the failure shapes."
  (list :outcome (list :exit-code exit-code :signal signal)
        :stdout (list :text stdout :lossy stdout-lossy :spill-path stdout-spill)
        :stderr (list :text stderr :lossy stderr-lossy :spill-path stderr-spill)))

(defun reject-result (condition)
  "One scripted handle whose DONE signals CONDITION."
  (list :reject condition))

(defclass fake-subprocess-runtime (subprocess-runtime)
    ((spawns :initform '() :accessor fake-subprocess-spawns)
     (handles :initform '() :accessor fake-subprocess-handles)
     (handler :initform (lambda (spec)
                          (declare (ignore spec))
                          (run-result ""))
              :accessor fake-subprocess-handler)
     (resolved :initform "rg" :accessor fake-subprocess-resolved)
     (unresolvable :initform nil :accessor fake-subprocess-unresolvable)
     (drop-readers :initform nil :accessor fake-subprocess-drop-readers))
  (:documentation
   "A scriptable subprocess provider: SPAWN records every spec and answers a handle
scripted by the armed HANDLER, and executable resolution answers RESOLVED.

The source declared this with `cordis:defservice'; the native seam is a plain
native service, so the class is an ordinary defclass over it and a fixture mounts
an instance through the compat adapter, provided under the `subprocess' key."))

(defmethod subprocess-resolve-executable ((runtime fake-subprocess-runtime)
                                          command &optional env signal)
  (declare (ignore env signal))
  (if (fake-subprocess-unresolvable runtime)
      (error 'subprocess-executable-not-found-error :command command :absolute nil)
      (fake-subprocess-resolved runtime)))

(defmethod subprocess-spawn ((runtime fake-subprocess-runtime) spec)
  (push spec (fake-subprocess-spawns runtime))
  (let* ((script (funcall (fake-subprocess-handler runtime) spec))
         (rejected (member :reject script))
         (handle (make-instance
                  'fake-handle
                  :outcome (getf script :outcome)
                  :failure (getf script :reject)
                  :collected
                  (unless (or rejected (fake-subprocess-drop-readers runtime))
                    (let ((stdout (getf script :stdout))
                          (stderr (getf script :stderr)))
                      (list :stdout (make-instance 'fake-reader
                                                   :text (getf stdout :text)
                                                   :lossy (getf stdout :lossy)
                                                   :spill-path (getf stdout :spill-path))
                            :stderr (make-instance 'fake-reader
                                                   :text (getf stderr :text)
                                                   :lossy (getf stderr :lossy)
                                                   :spill-path (getf stderr :spill-path))))))))
    (let ((signal (getf spec :signal)))
      (when signal
        (abort-signal-listen signal
                             (lambda (reason)
                               (declare (ignore reason))
                               (setf (fake-handle-terminated handle) t)))))
    (push handle (fake-subprocess-handles runtime))
    handle))

;;; ---------------------------------------------------------------------------
;;; The recording spill backend
;;; ---------------------------------------------------------------------------

(defclass fake-spill-store (spill-store)
  ((saves :initform '() :accessor fake-spill-saves)
   (fail-with :initform nil :accessor fake-spill-fail-with))
  (:documentation "A recording spill backend; arm FAIL-WITH to script a storage failure.

The source declared the same subclass with `cordis:defservice'.  A native backend
is a plain class, so MOUNT-FAKE-SPILL-STORE constructs it and publishes it through
the compat adapter under the seam's key."))

(defmethod save-text ((store fake-spill-store) input)
  (when (fake-spill-fail-with store)
    (error (fake-spill-fail-with store)))
  (push input (fake-spill-saves store))
  (list :locator (concatenate 'string "/spill/" (getf input :suggested-name))
        :bytes (length (sb-ext:string-to-octets (getf input :content)
                                                :external-format :utf-8))
        :retrieval-hint "Use the fake retrieval hint."))

(defun mount-fake-spill-store (ctx)
  "Mount a fresh fake spill backend over CTX under the seam's key."
  (let ((store (make-instance 'fake-spill-store)))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list store)
           :provide (list (cons (eikonal.harness.native.service:service-name store)
                                +spill-store-service-name+))))
    store))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defun merge-config (&optional (overrides '()))
  "OVERRIDES layered over the cases' default service config, later wins."
  (let ((result (list :sample-over-cap-glob-results t)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun setup (&key config spill)
  "Mount the services the tools run inside, and answer the pieces a case reads.

Answers (VALUES CTX SUBPROCESS SPILL FIBER)."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (mount-fake-subprocess ctx)
    (when spill
      (mount-fake-spill-store ctx))
    (let ((fiber (mount-tool-fs-search ctx (merge-config config))))
      (values ctx (subprocess-of ctx) (and spill (spill-of ctx)) fiber))))

;;; ---------------------------------------------------------------------------
;;; Calling and reading a result
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0
  "Makes every call id this run mints distinct.")

(defun call (ctx name args &key agent signal parent)
  "Execute NAME through CTX's registry and answer the final result."
  (incf *call-counter*)
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id (format nil "call-~d" *call-counter*)
                 :name name
                 :arguments args
                 :signal (or signal (make-abort-signal)))
           (when agent (list :agent agent))
           (when parent (list :parent parent)))))

(defun text (result)
  "RESULT's text blocks joined, the model-facing content."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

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

(defun field (object key)
  "KEY's value in the wire OBJECT, or NIL when absent."
  (json-object-field object key))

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
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'fs-search-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness filesystem discovery tools Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness filesystem discovery tools test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
