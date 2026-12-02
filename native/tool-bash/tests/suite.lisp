;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Two fixtures carry this file.  The first is the assertion and scratch
;;;; helpers every suite in this checkout shares.  The second is the deployment:
;;;; a context carrying the prompt registry, the tool registry, the agent
;;;; registry, the session store, the shell-env registry, and — because the
;;;; `bash' tool drives a REAL shell here — the local bash executor over the local
;;;; subprocess provider.  The module is mounted as a native service through the
;;;; compat bridge, so its constructor receives the instances HOST-SERVICE
;;;; resolves and the tools register themselves into the registry.  A case that
;;;; wants the generic job runtime mounts the process-local registry and a
;;;; controller, which is the port's stand-in for the unported `tool-jobs'.

(in-package #:eikonal.harness.native.tool-bash/tests)

(def-suite tool-bash-suite
  :description "The model-facing bash tool: the renderers, the generic-task adaptation, the definition and its argument checks, the escalation choreography, and the request it builds.")

(in-suite tool-bash-suite)
(defun mount-native-executor (ctx)
  "Select native execution through the native service, as the tree's row does."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-executor:make-native-executor
                :registry (cordis:context-get
                           ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
         :provide nil)))

(defun mount-bash-local (ctx &optional config)
  "Mount the native unconfined bash executor over CTX, provided under the shell key.

The fixture hands the executor the subprocess provider through its constructor,
which is the wiring the tree's hosted rule performs, and MOUNT-NATIVE-SHELL maps
the executor's native service key onto the shell seam's own key, so this suite's
HOST-SERVICE read meets the instance a consumer would."
  (let ((executor (make-local-bash-executor
                   :subprocess (eikonal.harness.native.compat:host-service
                                ctx +subprocess-service-name+)
                   :configuration config)))
    (eikonal.harness.test-support.shell-testkit:mount-native-shell ctx executor)))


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

(defun wait-until (predicate &key (seconds 20))
  "Poll PREDICATE every ten milliseconds until it answers non-NIL or SECONDS pass."
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (let ((value (funcall predicate)))
        (when value (return value))
        (when (> (get-internal-real-time) deadline) (return nil))
        (sleep 0.01)))))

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

(defun make-scratch-dir (&optional (prefix "dsh-tool-bash-"))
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

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +tool-runtime-service-name+))

(defun shell-of (ctx)
  "The shell executor CTX provides."
  (cordis:context-get ctx +shell-service-name+))

(defun root-get (ctx name)
  "The deployment-wide service NAME, read from the root context."
  (cordis:context-get (cordis:context-root ctx) name))

;;; ---------------------------------------------------------------------------
;;; Mounting the native service
;;; ---------------------------------------------------------------------------

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  The optional members of the native service's plist — the sandbox-policy
resolver, the job registry, and the approval service — are absent in some
deployments, and absence is a value here rather than a failed mount."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun mount-local-jobs (ctx &optional config)
  "Mount the native local job registry over CTX, provided under the consumer key.

The fixtures name job ids up front, so `:ID-MODE' defaults to `sequential'.  The
agent registry a live owner is validated against is injected at construction —
the same instance the row's hosted rule reads with HOST-SERVICE — so the service
itself never resolves a sibling through the context.  Answers the adapter's
fiber, whose disposal drains and stops the registry."
  (let* ((config (if (member :id-mode config)
                     config
                     (list* :id-mode "sequential" config)))
         (registry (eikonal.harness.native.jobs-local:make-local-job-registry
                    :configuration config
                    :agents (optional-host-service ctx +agents-service-name+)
                    :warn (lambda (control &rest arguments)
                            (apply #'cordis:logger-warn
                                   (cordis:context-logger ctx) control arguments)))))
    (multiple-value-bind (registry fiber)
        (eikonal.harness.test-support.jobs-testkit:mount-native-jobs ctx registry)
      (declare (ignore registry))
      fiber)))

(defun mount-native-approval (ctx &optional configuration)
  "Mount the native approval service over CTX, provided under the consumer key.

CONFIGURATION is the row's own config plist (`:POLICY' is the one key).  The
service's mandatory projection registry and optional prompt registry are resolved
with HOST-SERVICE from the composition the fixture already mounted — the same
instances the row's hosted rule injects.  The adapter's `:provide' mapping
publishes the native instance under the legacy module's service key, so the
tool-bash source's legacy protocol spelling reaches it unchanged.  Answers the
adapter's fiber."
  (let* ((projections (eikonal.harness.native.compat:host-service
                       ctx +session-projections-service-name+))
         (prompts (eikonal.harness.native.compat:host-service
                   ctx +system-prompt-service-name+))
         (service (make-approval-service
                   :context ctx
                   :projections projections
                   :system-prompt prompts
                   :configuration configuration)))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list service)
           :provide
           (list (cons :approval-service +approval-service-name+))))))

(defun tool-bash-services (ctx)
  "The service instances the native bash tool is constructed from.

CTX is the context the registrations land in.  The tool registry, the prompt
registry, the shell executor, and the shell-env registry are required; the
sandbox-policy resolver, the job registry, and the approval service are optional,
which is how the source treated a `context-get' that could answer nothing.

HOST-SERVICE asks CTX and falls back to its root, because a preset row activates
in a scope where a root-provided sibling is not visible without an inject
declaration — the same read the tree's hosted rule performs.  A required service
that is missing signals here, so a composition missing its shell executor fails
before the service registers anything."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :tools (service +tool-runtime-service-name+)
          :prompts (service +system-prompt-service-name+)
          :shell (service +shell-service-name+)
          :shell-env (service +shell-env-service-name+)
          :sandbox-policy (optional-host-service ctx +sandbox-policy-service-name+)
          :jobs (optional-host-service ctx +jobs-service-name+)
          :approval (optional-host-service ctx +approval-service-name+))))

(defun mount-tool-bash (ctx &optional config)
  "Mount the native bash tool over CTX's services, as the tree's row does.

The bridge constructs the service from the instances TOOL-BASH-SERVICES reads and
provides nothing to the surrounding tree: the tool registers itself into the tool
registry and its guidance into the prompt registry, so a scoped mount behaves like
the plugin's.  Answers the plugin's fiber, whose disposal stops the service and
withdraws the registrations.  A refused configuration or composition is
re-signalled here, as PLUG does for a failed plugin load."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-tool-bash-service
                        :context ctx
                        :services (tool-bash-services ctx)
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

(defun make-agent (ctx id &key cwd (register t))
  "An agent named ID over a real session, optionally registered in CTX.

Answers (VALUES AGENT FIBER); FIBER owns the agent's own scope."
  (let* ((agent-fiber (plug ctx (lambda (inner config)
                                  (declare (ignore inner config))
                                  nil)))
         (store (cordis:context-get ctx +sessions-service-name+))
         (meta (list* :version +session-format-version+
                      :id id :created-at 0 :is-seeded nil
                      (when cwd (list :cwd cwd))))
         (session (session-store-create store (cordis:fiber-ctx agent-fiber) id meta))
         (agent (make-instance 'test-agent
                               :id id
                               :session session
                               :ctx (cordis:fiber-ctx agent-fiber))))
    (when register
      (agent-registry-register (cordis:context-get ctx +agents-service-name+) ctx agent))
    (values agent agent-fiber)))

(defun make-fake-agent (id &key cwd)
  "A detached agent carrying only the session identity a caller routes on.

Upstream's `agentInCwd': no context, no registry entry, no store entry, just the
session cwd the tool reads."
  (let* ((header (list :version +session-format-version+ :id id :created-at 0
                       :is-seeded nil :cwd cwd))
         (session (session-create id :header header)))
    (make-instance 'test-agent :id id :session session :ctx nil :inbox nil)))

;;; ---------------------------------------------------------------------------
;;; The deployment
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0
  "Makes every call id this run mints distinct.")

(defun mount-shell-env (ctx &optional config)
  "Mount the native shell-env service, provided under the consumer key."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.shell-env:make-shell-env-service
                :configuration config))
         :provide (list (cons :shell-env-service
                              eikonal.harness.native.shell-env:+shell-env-service-name+)))))

(defun boot (&key jobs (spill-dir nil) (executor-config nil) (config nil)
                  (dsh-home nil) (register-tool t))
  "Mount the services the tool runs inside, and answer the root context.

The order is the dependency order: the tool registry injects the prompt registry,
the tool profile injects the shell executor, and the executor resolves the
subprocess provider.  JOBS, when true, mounts the process-local job registry and a
global controller.  SPILL-DIR, when supplied, is the subprocess provider's spill
directory seam.  DSH-HOME, when supplied, is the shell-env registry's home."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (when jobs
      (mount-local-jobs ctx)
      (job-registry-attach-controller (root-get ctx +jobs-service-name+) ctx "test-controller"))
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess
     ctx :spill-dir spill-dir)
    (mount-shell-env ctx (when dsh-home (list :dsh-home dsh-home)))
    (mount-bash-local ctx (or executor-config (list :timeout-ms 10000 :grace-ms 200)))
    (when register-tool
      (mount-tool-bash ctx config))
    ctx))

(defun setup (&key jobs (config nil))
  "The foreground deployment: no job runtime and no executor confinement."
  (boot :jobs jobs :config config))

;;; ---------------------------------------------------------------------------
;;; Calling and reading a result
;;; ---------------------------------------------------------------------------

(defun call (ctx name args &key agent (signal nil))
  "Execute NAME through CTX's registry and answer the final result."
  (incf *call-counter*)
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id (format nil "call-~d" *call-counter*)
                 :name name
                 :arguments args
                 :signal (or signal (make-abort-signal)))
           (when agent (list :agent agent)))))

(defun text (result)
  "RESULT's text blocks joined, the model-facing content."
  (if (getf result :is-error)
      (format nil "~{~a~}"
              (map 'list (lambda (block) (or (getf block :text) ""))
                   (getf result :content)))
      (format nil "~{~a~}"
              (map 'list (lambda (block) (or (getf block :text) ""))
                   (getf result :content)))))

(defun schema-of (ctx name)
  "The model-facing schema CTX registers under NAME, or NIL."
  (find name (tool-runtime-schemas (registry-of ctx))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun schema-names (ctx)
  "The registered tool names, in view order."
  (map 'list (lambda (schema) (getf schema :name)) (tool-runtime-schemas (registry-of ctx))))

;;; ---------------------------------------------------------------------------
;;; In-flight calls
;;; ---------------------------------------------------------------------------
;;; A Common Lisp call runs to completion inside itself, so a case that means to
;;; abort a call MID-FLIGHT runs the call on a helper thread and aborts from the
;;; main one — the port's answer for the original's `setTimeout(() => abort(), 50)'.

(defun run-async (thunk)
  "Run THUNK on a helper thread, answering a result box the caller joins."
  (let ((box (list :value nil :error nil)))
    (let ((thread (sb-thread:make-thread
                   (lambda ()
                     (handler-case (setf (getf box :value) (funcall thunk))
                       (error (condition) (setf (getf box :error) condition)))))))
      (values box thread))))

(defun await-async (box thread)
  "Join THREAD and answer the two values RUN-ASYNC's box holds."
  (sb-thread:join-thread thread)
  (values (getf box :value) (getf box :error)))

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
         (let ((results (run 'tool-bash-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness model-facing bash tool Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness model-facing bash tool test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
