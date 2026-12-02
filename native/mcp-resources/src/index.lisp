;;;; index.lisp --- scoped MCP resource providers and their two shared tables
;;;;
;;;; Port of `packages/mcp/mcp-resources/src/index.ts'.  The resource runtime
;;;; service owns one layer of configured servers per scope and the three shared
;;;; resource tools those servers make visible.  A server registers through the
;;;; context of the plugin that owns its connection, so its provider is visible to
;;;; that agent's scope and every descendant; a resource operation resolves the
;;;; caller-visible server before any network work begins.
;;;;
;;;; Two independences are the whole design.  The tools outlive any one server's
;;;; registering plugin — they are installed when a scope's first provider arrives
;;;; and withdrawn when its last one leaves — and they are owned by a scope minted
;;;; under the RUNTIME's own context rather than the registering plugin's, so a
;;;; server unloading cannot take the shared tools with it while a sibling still
;;;; needs them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `class McpResourceRuntime extends Service' with `static inject =
;;;;     ["tools"]' and a constructor that calls `ctx.inject(["systemPrompt"], …)'
;;;;     becomes MCP-RESOURCE-RUNTIME-SERVICE, a plain
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE service.  The tool registry and the prompt
;;;;     registry are constructor arguments — the prompt registry is optional, and
;;;;     may be NIL or a thunk — so no body resolves a service through
;;;;     `cordis:context-get'.  CONTEXT is only the registration context: the
;;;;     owner the provider registrations and the shared tools are made through.
;;;;     ACTIVATE registers the server-name prompt section and keeps its disposer;
;;;;     DEACTIVATE runs every kept disposer in reverse.  The shared tools are
;;;;     installed later, when the first provider arrives, so their disposers join
;;;;     the same list as they are created.
;;;;
;;;;   Registration takes the caller's context
;;;;     `this.ctx' inside `register' is the traceable proxy Cordis rebinds to the
;;;;     caller, so a registration made through `scope.ctx.mcpResources.register'
;;;;     belongs to that scope's fiber.  There is no proxy here, so
;;;;     MCP-RESOURCE-RUNTIME-REGISTER takes the registering context explicitly —
;;;;     the convention EIKONAL.HARNESS.CORE.SYSTEM-PROMPT, EIKONAL.HARNESS.NATIVE.TOOLS, and
;;;;     EIKONAL.HARNESS.SESSION.SESSION-PROJECTION already follow.
;;;;
;;;;   A provider is a function, not an object with a `request' member
;;;;     The original's `{ request(request, exec) }' interface is a single method,
;;;;     so the port's provider is that method: a function of the request plist and
;;;;     the caller's execution, answering the protocol result as lossless JSON.
;;;;
;;;;   There is no asynchrony
;;;;     Every `await' in the original interleaves with a promise the port does not
;;;;     have: `register' answers a plain disposer, the two yields of each
;;;;     generator effect are EFFECT.LISP's composite, and scope disposal is
;;;;     synchronous.  The teardown ordering the original's pending-fiber
;;;;     machinery proves is therefore a plain reverse-order release here.
;;;;
;;;;   The Loader namespace guard has no counterpart
;;;;     The original also proves the module keeps its namespace when its default
;;;;     export is unwrapped.  A Common Lisp package has no default export, so the
;;;;     same facts are read from the service's context name.
;;;;
;;;;   Refusals are named conditions
;;;;     The two plain `Error's — a server name already used in one scope, and a
;;;;     server the calling agent cannot see — are classes in ERRORS.LISP.

(in-package #:eikonal.harness.native.mcp-resources)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +mcp-resources-service-name+ 'mcp-resources
  "The name the service registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's `mcpResources' string: a context resolves a service by
whatever key it was provided under, and EQUAL keeps a symbol and a string apart,
so the name is one exported symbol every consumer imports.  A native service is
constructed with its registries instead, so this name is the tree row's key
rather than something the service reads.")

(alexandria:define-constant +mcp-resource-servers-section+ "mcp-resource-servers"
  :test #'equalp
  :documentation "The prompt section this service contributes, named as the original spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.  A string
rather than a symbol because it is a prompt section's own key, compared with
EQUAL against whatever a later registration spells.")

(defparameter +mcp-resources-inject+ (list +tool-runtime-service-name+)
  "The services the original plugin required: the registry the resource tools register into.

A list rather than a vector: it is the row's dependency spelling, and the native
service takes the registry instance as a constructor argument instead.  The
prompt registry is not here — it is optional and the native service accepts it as
a NIL-able (or thunk) member of its services plist, as the original's `ctx.inject'
waits for it.")

;;; ---------------------------------------------------------------------------
;;; One scope's server layer
;;; ---------------------------------------------------------------------------

(defstruct (resource-layer (:constructor %make-resource-layer ()))
  "One scope's complete contribution to the server registry.

SERVERS is a named table, so a name repeated within one scope earns the scope its
own diagnostic and the undo removes exactly the insertion it made.  DISPOSE-TOOLS
holds the shared resource tools installed for this layer, released with its last
server; NIL means no provider was ever registered here."
  (servers nil)
  (dispose-tools nil))

(defun make-resource-layer ()
  "A fresh layer with its own server table and duplicate diagnostic."
  (let ((layer (%make-resource-layer)))
    (setf (resource-layer-servers layer)
          (make-named-entries
           (lambda (name)
             (make-condition 'mcp-resource-server-registered-error :server name))))
    layer))

(defmethod layer-empty-p ((layer resource-layer))
  "Return T when LAYER holds no server, so its scope can be reclaimed."
  (named-entries-empty-p (resource-layer-servers layer)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service mcp-resource-runtime-service
    (:documentation
     "Scoped resource access plus the three tools shared by configured MCP servers.

CONTEXT is the registration context: the owner the provider registrations and
the shared tools are made through.  SERVICES is the plist of instances the
composition supplies: `:TOOLS' is the required tool registry and `:PROMPTS' is
the optional prompt registry (NIL, or a thunk answering one).  CONFIGURATION is
the row's own configuration plist; this module has none of its own, so an
omitted value is the normal shape.

ACTIVATE registers the server-name prompt section when a prompt registry was
supplied and keeps its disposer.  The shared tools are installed when a scope's
first provider registers, and each installation's disposer joins the same list;
DEACTIVATE runs every kept disposer in reverse.")
  ((context :initarg :context
            :reader mcp-resource-runtime-service-context)
   (services :initarg :services
             :reader mcp-resource-runtime-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader mcp-resource-runtime-service-configuration)
   (layers :initform (make-scoped-layers
                      (lambda (scope)
                        (declare (ignore scope))
                        (make-resource-layer))
                      (lambda () nil))
           :reader mcp-resource-runtime-service-layers)
   (disposers :initform '()
              :accessor mcp-resource-runtime-service-disposers)))

(defun %service-tools (runtime)
  "The tool registry RUNTIME's three tools register through.

Signals when the composition supplied none, so a miswired deployment fails at
ACTIVATE rather than when the first provider arrives."
  (let ((tools (getf (mcp-resource-runtime-service-services runtime) :tools)))
    (unless tools
      (error "mcp-resources: the :tools service was not supplied"))
    tools))

(defun %service-prompts (runtime)
  "The prompt registry RUNTIME contributes its section to, or NIL.

An optional dependency: a composition without one simply publishes no
server-name section, which is what the original's optional `ctx.inject' child
meant.  A thunk is accepted because the composition may mount this service before
the prompt registry exists."
  (let ((prompts (getf (mcp-resource-runtime-service-services runtime) :prompts)))
    (when (functionp prompts)
      (setf prompts (funcall prompts)))
    prompts))

;;; ---------------------------------------------------------------------------
;;; The prompt contribution
;;; ---------------------------------------------------------------------------

(defun %server-names (runtime context)
  "The caller-visible server names for one assembly, ascending.

The assembly's `:SCOPE' selects which layers participate: the context-global one
plus the scope chain, nearest scope winning a name."
  (sort (mapcar #'car
                (scoped-layers-merge (mcp-resource-runtime-service-layers runtime)
                                     (getf context :scope)
                                     #'resource-layer-servers))
        #'string<))

(defun %server-names-text (runtime context)
  "The section text for one assembly: the names, or nothing when there are none.

An empty answer contributes no section at all, which is what keeps a deployment
without MCP servers from mentioning them."
  (let ((names (%server-names runtime context)))
    (if (null names)
        ""
        (concatenate 'string
                     "## MCP resource servers"
                     (string #\Newline)
                     (string #\Newline)
                     "Use list_mcp_resources, list_mcp_resource_templates, or read_mcp_resource with one of these names as the server argument: "
                     (json-stringify (coerce names 'vector))
                     "."))))

(defun %register-prompt-section (runtime)
  "Register RUNTIME's server-name prompt section, answering its disposer or NIL.

No prompt registry means no registration, which keeps the module usable in a
composition that never assembles a system prompt."
  (let ((prompts (%service-prompts runtime)))
    (when prompts
      (system-prompt-section
       prompts
       (mcp-resource-runtime-service-context runtime)
       (list :name +mcp-resource-servers-section+
             :order (system-prompt-get-section-order prompts :mcp-servers)
             :interpolate nil
             :text (lambda (context) (%server-names-text runtime context)))))))

(defmethod activate ((runtime mcp-resource-runtime-service))
  "Validate the composition and publish the server-name prompt section.

The tool registry is checked first, so a deployment that forgot it registers
nothing at all.  The prompt section's disposer is the first entry in the kept
list; the shared tools' disposers are pushed as their scopes' first providers
arrive."
  (%service-tools runtime)
  (let ((section (%register-prompt-section runtime)))
    (setf (mcp-resource-runtime-service-disposers runtime)
          (if section (list section) '())))
  runtime)

(defmethod deactivate ((runtime mcp-resource-runtime-service))
  "Withdraw every registration in reverse order.

The shared tools were installed after the prompt section, so they are released
first and the section last.  Safe after a partial ACTIVATE, whose list is then
whatever had already been collected."
  (dolist (dispose (reverse (mcp-resource-runtime-service-disposers runtime)))
    (funcall dispose))
  (setf (mcp-resource-runtime-service-disposers runtime) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; The caller-visible resolution
;;; ---------------------------------------------------------------------------

(defun %request (runtime server request exec)
  "Resolve the caller-visible SERVER and run REQUEST against its provider.

The resolution happens before any operation, so an unknown or out-of-scope server
is refused without touching a connection."
  (let* ((merged (scoped-layers-merge (mcp-resource-runtime-service-layers runtime)
                                      (execution-agent exec)
                                      #'resource-layer-servers))
         (provider (cdr (assoc server merged :test #'equal))))
    (unless provider
      (error 'mcp-resource-server-unavailable-error :server server))
    (funcall provider request exec)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun %track-tools (runtime disposer)
  "Record DISPOSER among RUNTIME's kept registrations and answer it.

The service owns the shared tools' lifetime, so the same disposer that a
scope's last provider would run is also run by DEACTIVATE; every disposer this
module creates is idempotent, which makes the second run harmless."
  (push disposer (mcp-resource-runtime-service-disposers runtime))
  disposer)

(defun %register-tools (runtime scope)
  "Install the shared resource tools for SCOPE, answering their disposer.

The tools are owned by a scope minted under the RUNTIME's context — not the
registering plugin's — so they outlive any one server's owner.  The minted scope
is created by the first step and released by the last, which is what makes a
failed tool registration leave no scope behind."
  (let ((self (mcp-resource-runtime-service-context runtime))
        (tools (%service-tools runtime))
        (requester (lambda (server request exec)
                     (%request runtime server request exec))))
    (%track-tools
     runtime
     (if scope
         (let ((owned nil))
           (%ordered-effect
            self "mcpResources.tools"
            (list (lambda ()
                    (setf owned (create-scope self scope))
                    (lambda () (scope-raw-dispose owned)))
                  (lambda ()
                    (register-resource-tools (scope-ctx owned) tools requester)))))
         (%ordered-effect
          self "mcpResources.tools"
          (list (lambda ()
                  (register-resource-tools self tools requester))))))))

(defun mcp-resource-runtime-register (runtime ctx server provider)
  "Register one SERVER's PROVIDER in CTX's scope, answering this registration's disposer.

CTX decides both visibility and ownership: its scope chain is what a caller-visible
lookup walks, and its fiber is what unloading releases the registration with.  The
scope's first provider installs the shared tools and its last one withdraws them,
which keeps the tools alive while any sibling provider remains.

Signals MCP-RESOURCE-SERVER-REGISTERED-ERROR when SERVER is already live in this
scope."
  (let ((layers (mcp-resource-runtime-service-layers runtime))
        (scope (scope-of ctx))
        (disposal nil))
    (%ordered-effect
     ctx
     (format nil "mcpResources.register(~a)" server)
     (list
      ;; First, the invoker for the shared tools.  It is installed before the
      ;; provider so that a provider whose layer is the scope's last one can name
      ;; the tools to release, and released after the layer so that the layer has
      ;; already withdrawn the provider.
      (lambda ()
        (lambda ()
          (when disposal (funcall disposal))
          nil))
      ;; Then the layered registration, whose undo withdraws this provider and
      ;; releases the shared tools when the scope has no server left.
      (lambda ()
        (scoped-layers-effect
         layers ctx
         (lambda (layer)
           (let* ((servers (resource-layer-servers layer))
                  (first (named-entries-empty-p servers))
                  (remove (named-entries-insert servers server provider)))
             (handler-case
                 (when first
                   (setf (resource-layer-dispose-tools layer)
                         (%register-tools runtime scope)))
               (error (condition)
                 (funcall remove)
                 (error condition)))
             (lambda ()
               (funcall remove)
               (when (named-entries-empty-p servers)
                 (setf disposal
                       (funcall (resource-layer-dispose-tools layer))))
               nil)))
         :label (format nil "mcpResources.provider(~a)" server)))))))
