;;;; index.lisp --- the sandbox policy home as a native service
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox-policy (src/index.ts), with the plugin tail
;;;; replaced by a plain EIKONAL.HARNESS.NATIVE.SERVICE service.
;;;;
;;;; The single owner of the deployment's sandbox fallbacks plus per-session
;;;; resolution: the file-effect mode, the `workspace-write' root, and the override
;;;; kit.  Enforcing filesystem, one-shot bash, and terminal backends read the SAME
;;;; resolved policy here; the context describes that policy without inventorying
;;;; capabilities, while each backend retains its own enforcement dialect and each
;;;; tool owns its operation-specific denial and escalation guidance.
;;;;
;;;; Differences from the original (besides the native lifecycle):
;;;;
;;;;   The dependencies are constructor arguments
;;;;     The source's DEFSERVICE injected `sessionProjections' (mandatory) and
;;;;     depended on the prompt registry through CONTEXT-INJECT (optional).  Here
;;;;     PROJECTIONS and SYSTEM-PROMPT are `:initarg's, and CONTEXT is the
;;;;     registration context that owns the two effects.  No body resolves a
;;;;     service through `cordis:context-get'.  A deployment may enforce a policy
;;;;     without ever rendering it, so SYSTEM-PROMPT is optional; when it is
;;;;     stated, ACTIVATE contributes the request-time context.
;;;;
;;;;   Registration happens in ACTIVATE, not construction
;;;;     The source registered its projection fold in INITIALIZE-INSTANCE and its
;;;;     prompt context through CONTEXT-INJECT.  A native service stores every
;;;;     disposer and DEACTIVATE runs them in reverse, so both registrations move
;;;;     to ACTIVATE: the projection handle's disposer first, the prompt context's
;;;;     disposer second.  Construction still validates the configuration and
;;;;     resolves the workspace root, so an unusable deployment fails before any
;;;;     registration exists.
;;;;
;;;;   The readers are the legacy module's accessors, and the protocol is bridged
;;;;     SANDBOX-POLICY-DEFAULT-MODE, -WORKSPACE-ROOT, and -EXTRA-ROOTS are
;;;;     imported so this class extends the same generic functions a legacy
;;;;     consumer calls.  The retained projection handle is stored through the
;;;;     legacy module's internal %PROJECTION-HANDLE accessor for the same reason:
;;;;     the legacy SANDBOX-POLICY-RESOLVE and -OVERRIDE-OF are ordinary functions,
;;;;     not generic functions, and they read that accessor.  Native
;;;;     SANDBOX-POLICY-RESOLVE and -OVERRIDE-OF are this package's port of the same
;;;;     two functions; both pairs work on both classes, which is the two-way
;;;;     bridge the consumer wave needs before the tree row is swapped.
;;;;
;;;;   A mode is still a keyword, the keys are hyphenated, and the root is preserved
;;;;     See the source file's header; those readings are unchanged.

(in-package #:eikonal.harness.native.sandbox-policy)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +policy-context-name+ "sandbox:policy"
  :test #'equalp
  :documentation "The runtime-context entry the resolved policy is rendered into.")

(alexandria:define-constant +mode-projection-key+ "sandboxMode"
  :test #'equalp
  :documentation "The session-projection key the mode override folds into.")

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

(alexandria:define-constant +workspace-write-policy-suffix+
    ". Some platform temporary areas may also be writable."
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
  "The sandbox-mode projection's state schema: a mode, or null before one.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :mode (schemastery:schema-default +mode-schema+ :read-only)
         :workspace-root (schemastery:schema-string)
         :extra-roots (schemastery:schema-default
                       (schemastery:schema-array (schemastery:schema-string))
                       #())))
  "The service's configuration shape: the deployment's sandbox default.

`:MODE' defaults to `:READ-ONLY'.  `:WORKSPACE-ROOT' has no schema default on
purpose: the process working directory is resolved in the constructor so the
stored root is always absolute regardless of how it was supplied.  `:EXTRA-ROOTS'
is this port's addition (additional absolute directories `workspace-write' also
permits) and defaults to empty, so a deployment that never states it behaves
exactly as before.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun validate-config (config)
  "Validate CONFIG against the service's schema.

Answers two values like EIKONAL.HARNESS.SCHEMASTERY:SCHEMA-VALIDATE, which is the
shape Cordis' config channel expects: (VALUES CONFIG NIL) or (VALUES NIL ISSUES).
`:EXTRA-ROOTS' is accepted as a list as well as a vector, because a host builds
its configuration as a plist while the file-backed settings loader states an
array; the list is coerced before validation so both spellings mean the same
deployment."
  (let ((config (copy-list config)))
    (let ((extra (getf config :extra-roots)))
      (when (and (consp extra)
                 (every #'stringp extra))
        (setf (getf config :extra-roots) (coerce extra 'vector))))
    (schemastery:schema-validate +config-schema+ config)))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION, signalling the framework's validation condition.

ACTIVATE and construction call this before any slot is written, so a refused mode
leaves no half-mounted service behind."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    validated))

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
                            (format nil " and also under: ~{~a~^, ~}"
                                    (mapcar #'json-stringify extra))
                            "")
                        +workspace-write-policy-suffix+))
          ((eq mode :danger-full-access) +danger-full-access-policy-text+)
          (t (error 'unreachable-mode-error :mode mode)))))

(defun %context-session (context)
  "The session of the agent an assembly is for, or NIL without one."
  (let ((value (getf context :agent)))
    (if (typep value 'agent) (agent-session value) nil)))

(defun %policy-context-text (policy context)
  "The runtime-context text POLICY renders for CONTEXT's agent.

An agentless assembly contributes the empty string rather than omitting the entry."
  (let ((session (%context-session context)))
    (if session
        (render-policy-context (sandbox-policy-resolve policy (list :session session)))
        "")))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service sandbox-policy
    (:documentation
     "The sandbox-policy service, registered as the `sandbox-policy' service.

Owns the deployment default mode, the fallback workspace root, and the current
request-time policy section.  Tool layers call SANDBOX-POLICY-RESOLVE for each
execution so a session's mode log and immutable cwd travel together to every
enforcing capability.

CONFIGURATION is the row's own configuration plist (`:CONFIG' is the same
argument).  PROJECTIONS is the mandatory projection registry the mode fold
registers with; SYSTEM-PROMPT is the optional prompt registry the request-time
context is contributed to; CONTEXT is the registration context that owns both
effects.  No body resolves a service through `cordis:context-get'.

ACTIVATE registers the fold and the prompt context, keeping every disposer;
DEACTIVATE runs them in reverse.  Construction validates the configuration and
resolves the root first, so a relative root leaves no half-mounted service.")
  ((configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor sandbox-policy-configuration)
   (context :initarg :context
            :initform nil
            :reader sandbox-policy-context)
   (projections :initarg :projections
                :initarg :session-projections
                :initform nil
                :reader sandbox-policy-projections)
   (system-prompt :initarg :system-prompt
                  :initform nil
                  :reader sandbox-policy-system-prompt)
   (default-mode :initform :read-only
                 :accessor sandbox-policy-default-mode)
   (workspace-root :initform nil
                   :accessor sandbox-policy-workspace-root)
   (extra-roots :initform nil
                :accessor sandbox-policy-extra-roots)
   ;; The retained registration reader.  The accessor symbol belongs to the
   ;; legacy module: its SANDBOX-POLICY-RESOLVE / -OVERRIDE-OF are ordinary
   ;; functions and read the handle through this exact accessor.  Naming the slot
   ;; this way is what makes both protocol spellings reach a native instance.
   (projection-handle :initform nil
                      :accessor eikonal.harness.sandbox.sandbox-policy::%projection-handle)
   (disposers :initform '()
              :accessor sandbox-policy-disposers)))

(defmethod initialize-instance :after ((policy sandbox-policy) &key &allow-other-keys)
  "Validate the configuration and resolve the deployment root.

Both happen at construction, before anything is registered: a relative root or a
mode outside the closed vocabulary leaves no half-mounted service behind."
  (let* ((config (resolve-configuration (sandbox-policy-configuration policy)))
         (extra (or (getf config :extra-roots) '())))
    (setf (sandbox-policy-configuration policy) config
          (sandbox-policy-default-mode policy) (getf config :mode)
          (sandbox-policy-workspace-root policy)
          (%resolve-workspace-root (or (getf config :workspace-root) (%cwd)))
          (sandbox-policy-extra-roots policy)
          (map 'list #'%resolve-workspace-root extra))))

(defun %make-mode-projection ()
  "The `sandboxMode' projection unit this service registers."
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
   :state-version 1))

(defmethod activate ((policy sandbox-policy))
  "Register the mode fold and, when a prompt registry is stated, its context.

Every registration's disposer is kept the moment it lands, so a later failure is
withdrawn through DEACTIVATE and the context's rollback never leaves a handler
naming a dead service.  The projection registry is mandatory, as it was for the
source's injection."
  (let ((projections (sandbox-policy-projections policy))
        (context (sandbox-policy-context policy)))
    (unless projections
      (error "sandbox-policy requires a :PROJECTIONS registry instance"))
    (setf (sandbox-policy-disposers policy) '()
          (eikonal.harness.sandbox.sandbox-policy::%projection-handle policy) nil)
    (let ((disposers '()))
      (labels ((keep (dispose)
                 (setf disposers (append disposers (list dispose))
                       (sandbox-policy-disposers policy) disposers)))
        (handler-case
            (progn
              (let ((handle (session-projection-registry-register
                             projections context (%make-mode-projection))))
                (setf (eikonal.harness.sandbox.sandbox-policy::%projection-handle
                       policy)
                      handle)
                (keep (lambda () (projection-handle-dispose handle))))
              (let ((prompts (sandbox-policy-system-prompt policy)))
                (when prompts
                  (keep (system-prompt-context
                         prompts context
                         (list :name +policy-context-name+
                               :order (system-prompt-get-context-order
                                       prompts :sandbox-policy)
                               :text (lambda (assemble-context)
                                       (%policy-context-text policy
                                                             assemble-context)))))))
              policy)
          (error (condition)
            (deactivate policy)
            (error condition)))))))

(defmethod deactivate ((policy sandbox-policy))
  "Run every registration's disposer, in reverse registration order.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op and a released handle is already disposed."
  (dolist (dispose (reverse (sandbox-policy-disposers policy)))
    (funcall dispose))
  (setf (sandbox-policy-disposers policy) '()
        (eikonal.harness.sandbox.sandbox-policy::%projection-handle policy) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(defun sandbox-policy-resolve (policy &optional request)
  "Resolve the complete policy for one capability call.

REQUEST is a plist of `:SESSION' (whose immutable cwd becomes the workspace
boundary) and `:MODE' (an explicit approved override).  An approved explicit mode
outranks the session's last `sandbox/mode' event, which outranks the deployment
default; the configured root is the fallback for agentless calls and sessions
without a cwd.

Answers `:MODE' and `:WORKSPACE-ROOT', plus `:EXTRA-ROOTS' when the deployment
stated any, plus `:SESSION-ID' when a session was named — the source spreads that
key in conditionally, so an agentless answer has no such member rather than a null
one."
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

Answers the last logged mode, or NIL without one — the source's `undefined', which
is also how this port spells a projection state that is null."
  (projection-handle-state-of
   (eikonal.harness.sandbox.sandbox-policy::%projection-handle policy)
   session))
