;;;; index.lisp --- scoped MCP resource providers and their two shared tables
;;;;
;;;; Port of `packages/mcp/mcp-resources/src/index.ts'.  The `mcpResources'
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
;;;;   The service is a DEFSERVICE
;;;;     `class McpResourceRuntime extends Service' with
;;;;     `static inject = ["tools"]' and a constructor that calls
;;;;     `ctx.inject(["systemPrompt"], …)' is one CORDIS:DEFSERVICE here.  The
;;;;     optional prompt dependency is a CONTEXT-INJECT child of the service's own
;;;;     fiber, which is the same edge the original's constructor installs.
;;;;
;;;;   Registration takes the caller's context
;;;;     `this.ctx' inside `register' is the traceable proxy Cordis rebinds to the
;;;;     caller, so a registration made through `scope.ctx.mcpResources.register'
;;;;     belongs to that scope's fiber.  There is no proxy here, so
;;;;     MCP-RESOURCE-RUNTIME-REGISTER takes the registering context explicitly —
;;;;     the convention EIKONAL.HARNESS.CORE.SYSTEM-PROMPT, EIKONAL.HARNESS.CORE.TOOLS, and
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
;;;;     same facts are read from the plugin spec and the service's context name.
;;;;
;;;;   Refusals are named conditions
;;;;     The two plain `Error's — a server name already used in one scope, and a
;;;;     server the calling agent cannot see — are classes in ERRORS.LISP.

(in-package #:eikonal.harness.mcp.mcp-resources)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +mcp-resources-service-name+ 'mcp-resources
  "The name the service registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's `mcpResources' string: a context resolves a service by
whatever key it was provided under, and EQUAL keeps a symbol and a string apart,
so the name is one exported symbol every consumer imports.")

(defparameter +mcp-resource-servers-section+ "mcp-resource-servers"
  "The prompt section this service contributes, named as the original spells it.

A parameter rather than a constant: SBCL compares a string constant's new value
with the old one by EQL when it reloads a fasl, and two strings built from the
same text are never EQL, so a string constant cannot be reloaded.  A string
rather than a symbol because it is a prompt section's own key, compared with
EQUAL against whatever a later registration spells.")

(defparameter +mcp-resources-inject+ (list +tool-runtime-service-name+)
  "The services this plugin requires: the registry the resource tools register into.

A list rather than a vector: the inject resolver reads a list as service names and
refuses anything else.  The prompt registry is not here — it is optional and the
constructor waits for it through CONTEXT-INJECT, as the original's `ctx.inject'
does.")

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

(cordis:defservice mcp-resource-runtime (cordis:service)
    ((layers :initform (make-scoped-layers
                        (lambda (scope)
                          (declare (ignore scope))
                          (make-resource-layer))
                        (lambda () nil))
             :reader mcp-resource-runtime-layers))
  :provide +mcp-resources-service-name+
  :inject +mcp-resources-inject+
  :documentation
  "Scoped resource access plus the three tools shared by configured MCP servers,
registered as the `mcpResources' service.

Servers are keyed by scope: a provider registered through an agent's scope is
visible to that agent and its descendants and shadows a global server of the same
name.  The tools are installed per scope while that scope has servers and are
withdrawn when its last one leaves.")

(defmethod initialize-instance :after ((runtime mcp-resource-runtime)
                                       &key &allow-other-keys)
  "Contribute the server-name prompt section once the prompt registry appears.

The section is an effect of the injection child, so a prompt registry that is
mounted later still gets it and one that unmounts takes it away."
  (let ((ctx (cordis:service-ctx runtime)))
    (cordis:context-inject
     ctx (list +system-prompt-service-name+)
     (lambda (inner config)
       (declare (ignore config))
       (let ((prompts (cordis:context-get inner +system-prompt-service-name+)))
         (system-prompt-section
          prompts inner
          (list :name +mcp-resource-servers-section+
                :order (system-prompt-get-section-order prompts :mcp-servers)
                :interpolate nil
                :text (lambda (context) (%server-names-text runtime context))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The prompt contribution
;;; ---------------------------------------------------------------------------

(defun %server-names (runtime context)
  "The caller-visible server names for one assembly, ascending.

The assembly's `:SCOPE' selects which layers participate: the context-global one
plus the scope chain, nearest scope winning a name."
  (sort (mapcar #'car
                (scoped-layers-merge (mcp-resource-runtime-layers runtime)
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

;;; ---------------------------------------------------------------------------
;;; The caller-visible resolution
;;; ---------------------------------------------------------------------------

(defun %request (runtime server request exec)
  "Resolve the caller-visible SERVER and run REQUEST against its provider.

The resolution happens before any operation, so an unknown or out-of-scope server
is refused without touching a connection."
  (let* ((merged (scoped-layers-merge (mcp-resource-runtime-layers runtime)
                                      (getf exec :agent)
                                      #'resource-layer-servers))
         (provider (cdr (assoc server merged :test #'equal))))
    (unless provider
      (error 'mcp-resource-server-unavailable-error :server server))
    (funcall provider request exec)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun %register-tools (runtime scope)
  "Install the shared resource tools for SCOPE, answering their disposer.

The tools are owned by a scope minted under the RUNTIME's context — not the
registering plugin's — so they outlive any one server's owner.  The minted scope
is created by the first step and released by the last, which is what makes a
failed tool registration leave no scope behind."
  (let ((self (cordis:service-ctx runtime))
        (requester (lambda (server request exec)
                     (%request runtime server request exec))))
    (if scope
        (let ((owned nil))
          (%ordered-effect
           self "mcpResources.tools"
           (list (lambda ()
                   (setf owned (create-scope self scope))
                   (lambda () (scope-raw-dispose owned)))
                 (lambda ()
                   (register-resource-tools (scope-ctx owned) requester)))))
        (%ordered-effect
         self "mcpResources.tools"
         (list (lambda ()
                 (register-resource-tools self requester)))))))

(defun mcp-resource-runtime-register (runtime ctx server provider)
  "Register one SERVER's PROVIDER in CTX's scope, answering this registration's disposer.

CTX decides both visibility and ownership: its scope chain is what a caller-visible
lookup walks, and its fiber is what unloading releases the registration with.  The
scope's first provider installs the shared tools and its last one withdraws them,
which keeps the tools alive while any sibling provider remains.

Signals MCP-RESOURCE-SERVER-REGISTERED-ERROR when SERVER is already live in this
scope."
  (let ((layers (mcp-resource-runtime-layers runtime))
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
