;;;; tools.lisp --- the three shared model-facing resource tools
;;;;
;;;; Port of `packages/mcp/mcp-resources/src/tools.ts'.  Three tools adapt model
;;;; arguments to scoped resource operations: two listing operations that differ
;;;; only in their protocol method, and one read that takes an opaque URI.  Every
;;;; one answers the server's raw JSON and renders it through RENDER.LISP's
;;;; projection.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A request is a plist, and the protocol method keeps its wire spelling
;;;;     `{ method: 'resources/list'; cursor?: string }' becomes
;;;;     `(:method "resources/list" :cursor "…")'.  The method is an MCP protocol
;;;;     name a connection plugin sends verbatim, so it stays the string upstream
;;;;     spells; `:METHOD', `:CURSOR', and `:URI' are this port's own keys.
;;;;
;;;;   An absent cursor is an absent entry, not a NIL one
;;;;     `args.cursor === undefined' is the reader's second value, because NIL is
;;;;     both an absent entry and JSON false in this port's value model — so an
;;;;     explicitly stated null stays a stated `:CURSOR NULL' entry, as the
;;;;     original's spread keeps it.  The objects the registry hands a body are
;;;;     wire objects, so their keys are read with the wire-object reader.
;;;;
;;;;   `output.render' closes over nothing
;;;;     The original's arrow function reads `args.server' at render time.  The
;;;;     port's render callback is handed the same two arguments, so each tool's
;;;;     definition carries one function object and no captured state.

(in-package #:eikonal.harness.native.mcp-resources)

;;; ---------------------------------------------------------------------------
;;; The shared declarations
;;; ---------------------------------------------------------------------------

(defparameter +resource-tool-names+
  (vector "list_mcp_resources" "list_mcp_resource_templates" "read_mcp_resource")
  "The three tool names this module registers, in the original's declaration order.")

(defun %server-property ()
  "The `server' argument every resource tool requires."
  (list "type" "string" "required" t
        "description" "Configured MCP server name."))

(defun %cursor-property ()
  "The optional `cursor' argument the two listing tools accept."
  (list "type" "string"
        "description" "Continuation cursor returned by this server."))

(defun %resource-output ()
  "The output declaration every resource tool shares: unconstrained JSON, rendered
as attributed text with binary payloads described.

The callback reads the server out of the validated arguments, as the original's
`(args, value) => renderResourceResult(args.server, value)' does."
  (list :schema (list "type" "json")
        :render (lambda (args value)
                  (render-resource-result (json-object-field args "server")
                                          value))))

(defun %cursor-request (method args)
  "The request plist for METHOD, carrying ARGS's cursor only when it states one."
  (multiple-value-bind (cursor present) (json-object-field args "cursor")
    (list* :method method
           (when present (list :cursor cursor)))))

;;; ---------------------------------------------------------------------------
;;; The three definitions
;;; ---------------------------------------------------------------------------

(defun %list-resources-tool (request)
  "The `list_mcp_resources' definition, whose body routes through REQUEST."
  (define-tool
    (list :name "list_mcp_resources"
          :safety :read
          :description "List resources available from an MCP server."
          :parameters (list "server" (%server-property)
                            "cursor" (%cursor-property))
          :output (%resource-output)
          :execute (lambda (args exec)
                     (funcall request
                              (json-object-field args "server")
                              (%cursor-request "resources/list" args)
                              exec)))))

(defun %list-templates-tool (request)
  "The `list_mcp_resource_templates' definition, whose body routes through REQUEST."
  (define-tool
    (list :name "list_mcp_resource_templates"
          :safety :read
          :description "List parameterized resource URI templates from an MCP server."
          :parameters (list "server" (%server-property)
                            "cursor" (%cursor-property))
          :output (%resource-output)
          :execute (lambda (args exec)
                     (funcall request
                              (json-object-field args "server")
                              (%cursor-request "resources/templates/list" args)
                              exec)))))

(defun %read-resource-tool (request)
  "The `read_mcp_resource' definition, whose body routes through REQUEST."
  (define-tool
    (list :name "read_mcp_resource"
          :safety :read
          :description "Read an MCP resource by URI from the named server. Use a listed URI or an expanded resource template."
          :parameters (list "server" (%server-property)
                            "uri" (list "type" "string" "required" t
                                        "description" "Resource URI to read."))
          :output (%resource-output)
          :execute (lambda (args exec)
                     (funcall request
                              (json-object-field args "server")
                              (list :method "resources/read"
                                    :uri (json-object-field args "uri"))
                              exec)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-resource-tools (ctx registry request)
  "Register the three resource tools in CTX's scope through REGISTRY, answering their disposer.

REGISTRY is the tool registry instance the composition supplies; passing it in is
what keeps this module free of a service lookup.  REQUEST is called as (REQUEST
SERVER REQUEST EXEC) and answers the server's protocol result as lossless JSON; it
is the caller-aware operation the runtime resolves the server through.  The three
registrations land on CTX's fiber as one composite effect, so they appear together
and a duplicate name takes all of them back down — the order and the rollback a
generator's yields give the original."
  (%ordered-effect
   ctx "mcpResources.resourceTools"
   (list (lambda () (tool-runtime-register registry ctx (%list-resources-tool request)))
         (lambda () (tool-runtime-register registry ctx (%list-templates-tool request)))
         (lambda () (tool-runtime-register registry ctx (%read-resource-tool request))))))
