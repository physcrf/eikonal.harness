;;;; index.lisp --- the sandbox policy home
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox-policy (src/index.ts).
;;;;
;;;; The single owner of the deployment's sandbox fallbacks plus per-session
;;;; resolution: the file-effect mode, the `workspace-write' root, and the override
;;;; kit.  Enforcing filesystem, one-shot bash, and terminal backends read the SAME
;;;; resolved policy here; the context describes that policy without inventorying
;;;; capabilities, while each backend retains its own enforcement dialect and each
;;;; tool owns its operation-specific denial and escalation guidance.
;;;;
;;;; Eight differences from the original:
;;;;
;;;;   A mode is a keyword
;;;;     As in `session-mode.lisp': the closed union is three keywords, so `cond'
;;;;     can dispatch by EQL.  The mode the config schema fills in by default is the
;;;;     same keyword.
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `workspaceRoot' is `:WORKSPACE-ROOT' here, which is how this port spells
;;;;     every multi-word key.  `static Config' becomes the service's CONFIG slot,
;;;;     as it does for every other ported service.
;;;;
;;;;   The live agent is a runtime dependency
;;;;     The original imports `dsh-agent' for its types alone, because its only use
;;;;     is the `Context.agents' declaration merge.  Reading `agent.session' is a
;;;;     property read there and a call here, and the port's `assemble-context-for'
;;;;     puts the live agent in the context, so EIKONAL.HARNESS.CORE.AGENT is a real dependency
;;;;     rather than a type-only one.
;;;;
;;;;   The request-time contribution is an optional injection
;;;;     `ctx.inject(['systemPrompt'], …)' runs its callback when that service
;;;;     appears and again whenever its provider changes.  CORDIS:CONTEXT-INJECT is
;;;;     the same construct, so the policy service mounts and works with no prompt
;;;;     registry at all — which is what every non-prompt case here relies on.
;;;;
;;;;   `JSON.stringify' is the port's JSON writer
;;;;     The workspace-write text quotes the root as JSON, and JSON-STRINGIFY is
;;;;     this port's writer for exactly that: a string becomes its quoted form.
;;;;
;;;;   The root is checked for absolute spelling, not for host identity
;;;;     `isAbsolute' is `EIKONAL.HARNESS.UTIL.HOME-PATHS:ABSOLUTE-PATH-P', a leading separator
;;;;     and nothing more.  A root holding `..' or a symlink is preserved verbatim,
;;;;     which is the point: the enforcing provider resolves filesystem identity on
;;;;     its own host, and this owner must not rewrite what it was handed.
;;;;
;;;;   `process.cwd()' is the working directory without its trailing separator
;;;;     UIOP hands back a directory pathname whose namestring ends in a separator,
;;;;     where `process.cwd()' returns none; BOOT.APP-BOOT and CORDIS-LOADER trim it
;;;;     the same way.
;;;;
;;;;   The unreachable-mode branch is reachable, and kept
;;;;     The original's `default' arm narrows to `never' and exists only as a static
;;;;     exhaustiveness guard, marked with a v8 ignore.  Nothing type-level stops a
;;;;     caller here from handing RESOLVE a mode outside the vocabulary, so the arm
;;;;     is kept and signals.

(in-package #:eikonal.harness.sandbox.sandbox-policy)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +sandbox-policy-service-name+ 'sandbox-policy
  "The name the policy service registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context resolves a service by whatever key it was
provided under, and EQUAL keeps a symbol and a string apart, so the name is one
exported symbol every consumer imports rather than one string each spells.")

(alexandria:define-constant +policy-context-name+ "sandbox:policy"
  :test #'equalp
  :documentation "The runtime-context entry the resolved policy is rendered into.

A string, because it is the name a model-facing snapshot shows and the name a
composition would shadow.")

(alexandria:define-constant +mode-projection-key+ "sandboxMode"
  :test #'equalp
  :documentation "The session-projection key the mode override folds into.

A string, because it is the key this unit's value and its checkpoint row carry on
the wire and in the durable projection cache.")

(defparameter +read-only-policy-text+
  (concatenate 'string
               "Current DSH file policy: read-only. "
               "Any available operation enforced by the DSH file sandbox cannot "
               "modify files in the standing mode. "
               "Do not refuse a required modification from this policy alone: "
               "try an available tool normally and follow any denial and "
               "escalation guidance it returns.")
  "The read-only policy text, verbatim.")

(defparameter +workspace-write-policy-prefix+
  (concatenate 'string
               "Current DSH file policy: workspace-write. "
               "Any available operation enforced by the DSH file sandbox may "
               "modify files under the session workspace: ")
  "The workspace-write text up to the quoted root.")

(alexandria:define-constant +workspace-write-policy-suffix+ ". Some platform temporary areas may also be writable."
  :test #'equalp
  :documentation "The workspace-write text after the quoted root.")

(defparameter +danger-full-access-policy-text+
  (concatenate 'string
               "Current DSH file policy: danger-full-access. "
               "The DSH file sandbox does not restrict file modifications by "
               "available operations.")
  "The danger-full-access policy text, verbatim.")

(defparameter +mode-schema+
  (schemastery:schema-union
   (mapcar (lambda (mode) (schemastery:schema-const mode)) +sandbox-modes+))
  "The closed mode vocabulary as a schema.")

(defparameter +mode-state-schema+
  (schemastery:schema-union
   (append (mapcar (lambda (mode) (schemastery:schema-const mode)) +sandbox-modes+)
           (list (schemastery:schema-const nil))))
  "The sandbox-mode projection's state schema: a mode, or null before one.

State equals the public shape, as the original says, so this is the same union
with the nullable tail the original appends.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :mode (schemastery:schema-default +mode-schema+ :read-only)
         :workspace-root (schemastery:schema-string)
         :extra-roots (schemastery:schema-default
                       (schemastery:schema-array (schemastery:schema-string))
                       #())))
  "The plugin's configuration shape: the deployment's sandbox default.

`:MODE' defaults to `:READ-ONLY' — the fail-safe default, so a deployment that
wants a workspace-writable agent opts in explicitly.  `:WORKSPACE-ROOT' has NO
schema default on purpose: the process working directory is resolved in the
constructor so the stored root is always absolute regardless of how it was
supplied, and a member with no default is dropped when its key is absent, which is
how the port tells an omitted root from an empty one.

`:EXTRA-ROOTS' is an addition to the original: additional absolute directories
that `workspace-write' also permits writes under, on top of the workspace root
itself (and the platform temp areas WRITABLE-ROOTS already grants).  A host uses
it for a checkout or asset directory that is a working area whichever directory a
session was opened in — `eikonal' keeps `~/.quicklisp/local-projects' there.  It
defaults to empty, so a deployment that never states it behaves exactly as before.

The runner choice is NOT here (it is the `sandbox' provider's config), nor is any
per-family knob: this is the one shared policy home.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot.

`:EXTRA-ROOTS' is accepted as a list as well as a vector: a host builds its
configuration as a plist, so a list is the natural spelling there, while the
schema's array type is what the file-backed settings loader states.  The list is
coerced before validation, so both spellings mean the same deployment."
  (let ((config (copy-list config)))
    (let ((extra (getf config :extra-roots)))
      (when (and (consp extra)
                 (every #'stringp extra))
        (setf (getf config :extra-roots) (coerce extra 'vector))))
    (schemastery:schema-validate +config-schema+ config)))

;;; ---------------------------------------------------------------------------
;;; Paths and the rendered policy
;;; ---------------------------------------------------------------------------

(defun %cwd ()
  "The working directory, as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun %resolve-workspace-root (path)
  "PATH preserved as the execution-world root it spells, or refused.

The spelling is preserved rather than normalized, because enforcing providers
resolve filesystem identity on their host."
  (unless (absolute-path-p path)
    (error 'workspace-root-not-absolute-error))
  path)

(defun render-policy-context (policy)
  "Render POLICY without claiming which capabilities are mounted.

POLICY is a resolved plist as SANDBOX-POLICY-RESOLVE answers it.  Extra writable
roots, when the deployment states any, are named after the workspace root: the
model reads this text to know where it may write, so a root the fence allows but
the text omits would read as a denial waiting to happen."
  (let ((mode (getf policy :mode))
        (extra (getf policy :extra-roots)))
    (cond ((eq mode :read-only) +read-only-policy-text+)
          ((eq mode :workspace-write)
           (concatenate 'string
                        +workspace-write-policy-prefix+
                        (json-stringify (getf policy :workspace-root))
                        (if extra
                            ;; 后面的 +…-SUFFIX+ 自带句点收尾，这里不要再加一个。
                            (format nil " and also under: ~{~a~^, ~}"
                                    (mapcar #'json-stringify extra))
                            "")
                        +workspace-write-policy-suffix+))
          ((eq mode :danger-full-access) +danger-full-access-policy-text+)
          (t (error 'unreachable-mode-error :mode mode)))))

(defun %context-session (context)
  "The session of the agent an assembly is for, or NIL without one.

CONTEXT is the caller's per-assembly plist, whose `:AGENT' is the live agent
EIKONAL.HARNESS.CORE.AGENT:ASSEMBLE-CONTEXT-FOR puts there.  A context that states no agent,
or states something that is not one, is an assembly with no session to resolve a
policy for."
  (let ((value (getf context :agent)))
    (if (typep value 'agent) (agent-session value) nil)))

(defun %policy-context-text (policy context)
  "The runtime-context text POLICY renders for CONTEXT's agent.

An agentless assembly contributes the empty string rather than omitting the entry,
which is what the original's `?? \'\'' does."
  (let ((session (%context-session context)))
    (if session
        (render-policy-context (sandbox-policy-resolve policy (list :session session)))
        "")))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice sandbox-policy (cordis:service)
    ((default-mode :initform :read-only :accessor sandbox-policy-default-mode)
     (workspace-root :initform nil :accessor sandbox-policy-workspace-root)
     ;; 主机额外批准的可写根（`~/.quicklisp/local-projects' 这类常驻工作区）；
     ;; 只有 :WORKSPACE-WRITE 才用得上，见 WRITABLE-ROOTS。
     (extra-roots :initform nil :accessor sandbox-policy-extra-roots)
     ;; 0.2.1-rc.3: retain the registration's reader instead of asking the registry.
     (projection-handle :initform nil :accessor %projection-handle))
  :inject (list +session-projections-service-name+)
  :config #'validate-config
  :documentation
  "The sandbox-policy service, registered as the `sandbox-policy' service.

Owns the deployment default mode, the fallback workspace root, and the current
request-time policy section.  Tool layers call SANDBOX-POLICY-RESOLVE for each
execution so a session's mode log and immutable cwd travel together to every
enforcing capability.

The projection registry is a mandatory injection, because the mode fold is
registered at construction: the service does not exist without the registry that
drives it.  The prompt registry is an optional one, because a deployment may
enforce a policy without ever rendering it.")

(defmethod initialize-instance :after ((policy sandbox-policy) &key &allow-other-keys)
  "Resolve the deployment default, register the fold, and join the snapshot.

The workspace root is resolved before anything is registered, so a relative root
leaves no half-mounted service behind: construction signals and the fiber fails."
  (let* ((config (cordis:service-config policy))
         (ctx (cordis:service-ctx policy)))
    (setf (sandbox-policy-default-mode policy) (getf config :mode)
          (sandbox-policy-workspace-root policy)
          (%resolve-workspace-root (or (getf config :workspace-root) (%cwd)))
          (sandbox-policy-extra-roots policy)
          (map 'list #'%resolve-workspace-root
               (or (getf config :extra-roots) '())))
    (setf (%projection-handle policy)
          (session-projection-registry-register
           (cordis:context-get ctx +session-projections-service-name+)
           ctx
     (make-projection-definition
      :key +mode-projection-key+
      :state-schema +mode-state-schema+
      :init (lambda (header inherited)
              (declare (ignore header inherited))
              nil)
      :apply (lambda (state event)
               (if (eq (event-type event) :sandbox/mode)
                   (sandbox-mode-event-mode event)
                   state))
      :state-version 1)))
    (cordis:context-inject
     ctx (list +system-prompt-service-name+)
     (lambda (scope config)
       (declare (ignore config))
       (let ((prompts (cordis:context-get scope +system-prompt-service-name+)))
         (system-prompt-context
          prompts scope
          (list :name +policy-context-name+
                :order (system-prompt-get-context-order prompts :sandbox-policy)
                :text (lambda (context) (%policy-context-text policy context)))))))))

(defun sandbox-policy-resolve (policy &optional request)
  "Resolve the complete policy for one capability call.

REQUEST is a plist of `:SESSION' (whose immutable cwd becomes the workspace
boundary) and `:MODE' (an explicit approved override).  An approved explicit mode
outranks the session's last `sandbox/mode' event, which outranks the deployment
default; the configured root is the fallback for agentless calls and sessions
without a cwd.

Answers the fully resolved per-call plist: `:MODE' and `:WORKSPACE-ROOT', plus
`:EXTRA-ROOTS' when the deployment stated any (an addition to the original; it is
absent otherwise, exactly as `:SESSION-ID' is), plus `:SESSION-ID' when a session
was named — the original spreads that key in conditionally, so an agentless answer
has no such member rather than a null one."
  (let* ((session (getf request :session))
         (mode (or (getf request :mode)
                   (and session (sandbox-policy-override-of policy session))
                   (sandbox-policy-default-mode policy)))
         (extra (sandbox-policy-extra-roots policy)))
    (list* :mode mode
           :workspace-root
           (%resolve-workspace-root
            (or (and session (session-header-cwd (session-header session)))
                (sandbox-policy-workspace-root policy)))
           (append (when extra (list :extra-roots (copy-list extra)))
                   (when session (list :session-id (session-id session)))))))

(defun sandbox-policy-override-of (policy session)
  "Read SESSION's override without applying the deployment default.

Answers the last logged mode, or NIL without one — the original's `undefined',
which is also how this port spells a projection state that is null."
  (projection-handle-state-of (%projection-handle policy) session))
