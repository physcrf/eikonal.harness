;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `mcp-resources/tests/resources.spec.ts'.  One fixture mounts the
;;;; composition every case drives — the prompt registry, the tool registry, and
;;;; this module's service — and each case registers providers through it exactly
;;;; as a configured server's connection plugin does.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The presentation-mode matrix is not ported
;;;;     Three cases (`it.each(['native', 'ptc', 'both'])' on the empty-server
;;;;     case, and the case that removes PTC declarations and bindings) drive
;;;;     `run_code' through a local `BindingProbe' runtime.  The PTC transport, its
;;;;     declarations and bindings, and their disposal cascade belong to
;;;;     `eikonal.harness.native.tools', which this checkout tests at its own level
;;;;     (`native/tools/tests/ptc.lisp'); this module registers through the same
;;;;     TOOL-RUNTIME-REGISTER call in every mode, so the port drives the
;;;;     NATIVE presentation, which is the one every deployment has.  The two
;;;;     facts the PTC cases establish for this module — that the tools are present
;;;;     while a provider is, and absent once it unloads — are asserted here
;;;;     directly.
;;;;
;;;;   A synchronous teardown replaces the promise-ordering case
;;;;     The original's `awaits scoped tool teardown before its provider owner
;;;;     finishes unloading' gates an asynchronous cleanup with
;;;;     `Promise.withResolvers' and drains microtasks with `setImmediate'.  Scope
;;;;     disposal is synchronous here (EIKONAL.HARNESS.CORE.SCOPE's DISPOSE is FIBER-DISPOSE),
;;;;     so there is no pending-fiber boundary to order; the case keeps its
;;;;     observable claim — an owner's disposal withdraws its tools — as
;;;;     DISPOSES-A-SCOPED-PROVIDERS-TOOLS-WITH-ITS-SCOPE.
;;;;
;;;;   A provider is a function and a call is a synchronous return
;;;;     `{ request }' becomes a function of (request exec), and every `await' is
;;;;     simply the value.  A counting/recording provider is the port's stand-in
;;;;     for `vi.fn()', and it records the execution as well as the request, which
;;;;     is what the original reads `calls[i][1].signal' for.
;;;;
;;;;   `createScope' is called directly
;;;;     The original's `resourceScope' mounts a plugin that injects
;;;;     `["mcpResources", "tools"]' and mints a scope inside it.  A Common Lisp
;;;;     scope is minted from any active context, so the cases call CREATE-SCOPE
;;;;     (or a plain function plugin for an owner) directly.
;;;;
;;;;   The module is mounted as a native service
;;;;     The source mounts the Cordis plugin `mcp-resource-runtime'.  Here
;;;;     MOUNT-MCP-RESOURCES constructs MCP-RESOURCE-RUNTIME-SERVICE from the
;;;;     tool and prompt registry instances MCP-RESOURCES-SERVICES resolves with
;;;;     the compat bridge's HOST-SERVICE, and mounts it through
;;;;     NATIVE-CONTEXT-PLUGIN with `:provide nil`: the service registers its
;;;;     prompt section and its tools into the surrounding registries, so it does
;;;;     not publish itself back to the tree.  The fixture keeps the instance in
;;;;     *RUNTIMES* keyed by its context, because a `:provide nil' mount has no
;;;;     consumer-visible service key to resolve it by.
;;;;
;;;;     A provider owner is a plain function plugin.  The source builds one with
;;;;     `context-inject' on the `mcpResources' key so the registration lands on
;;;;     the plugin's fiber; here the instance is already known, and a function
;;;;     plugin's context is the registration owner — which is the same lifetime
;;;;     the inject child gave the source.

(in-package #:eikonal.harness.native.mcp-resources/tests)

(def-suite mcp-resources-suite
  :description "Scoped MCP resource providers, the three shared resource tools, and the server-name prompt section.")

(in-suite mcp-resources-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (context-plugin ctx plugin config)))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defvar *runtimes* (make-hash-table :test 'eq)
  "The native service mounted over each test context, keyed by that context.

A `:provide nil' mount publishes no consumer-visible service key, so the fixture
retains the instance itself instead of resolving it back out of the tree.")

(defun services-context ()
  "A fresh context carrying the prompt and tool registries the service needs.

The prompt registry is mounted first because the tool registry injects it.  The
execution form is a composition decision: mount the native executor the way a
shipped composition does."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx :configuration '())
    (tool-runtime-set-executor (context-get ctx +tool-runtime-service-name+)
                               (make-native-tool-executor))
    ctx))

(defun mcp-resources-services (ctx)
  "The service instances the native resource runtime is constructed from.

CTX is the context the registrations land in.  The tool registry is required;
the prompt registry is optional, so a composition that mounts none still carries
the three tools and their scoped providers.  HOST-SERVICE asks CTX and falls back
to its root, which is the read a preset row performs."
  (flet ((service (name)
           (eikonal.harness.native.compat:host-service ctx name)))
    (list :tools (service +tool-runtime-service-name+)
          :prompts (service +system-prompt-service-name+))))

(defun mount-mcp-resources (ctx &optional config)
  "Mount the native resource runtime over CTX's services, as a tree row does.

The bridge constructs the service from the instances MCP-RESOURCES-SERVICES reads
and provides nothing back to the surrounding tree: the prompt section registers
into the prompt registry and the tools into the tool registry, so a scoped mount
behaves like the plugin's.  Answers the plugin's fiber, whose disposal stops the
service and withdraws every registration it kept."
  (let* ((runtime (make-mcp-resource-runtime-service
                   :context ctx
                   :services (mcp-resources-services ctx)
                   :configuration config))
         (fiber (context-plugin
                 ctx 'eikonal.harness.native.compat:native-context-plugin
                 (list :services (list runtime) :provide nil))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    (setf (gethash ctx *runtimes*) runtime)
    fiber))

(defun mounted (&optional config)
  "A fresh context with the prompt registry, the tool registry, and this service."
  (let ((ctx (services-context)))
    (mount-mcp-resources ctx config)
    ctx))

(defun runtime-of (ctx)
  "The native resource runtime mounted over CTX, or its root context."
  (or (gethash ctx *runtimes*)
      (gethash (cordis:context-root ctx) *runtimes*)
      (error "no native mcp-resources service mounted over ~a" ctx)))

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

(defun prompts-of (ctx)
  "The prompt registry CTX provides."
  (context-get ctx +system-prompt-service-name+))

(defun owner-plugin (ctx server provider &optional owner)
  "Mount a server-owning plugin under CTX, answering its fiber.

OWNER, when given, is the scope key the registration is made through — the
original's `createScope(inner, owner).ctx.mcpResources.register(…)'.  A plain
function plugin is the port's stand-in for the inject child: its context owns the
registration, so disposing its fiber withdraws the provider."
  (let ((runtime (runtime-of ctx)))
    (context-plugin
     ctx
     (lambda (inner config)
       (declare (ignore config))
       (let ((register-ctx (if owner
                               (scope-ctx (create-scope inner owner))
                               inner)))
         (mcp-resource-runtime-register runtime register-ctx server provider))))))

(defun register (ctx server provider &optional scope-ctx)
  "Register SERVER's PROVIDER through SCOPE-CTX, or through CTX itself."
  (mcp-resource-runtime-register (runtime-of ctx) (or scope-ctx ctx) server provider))

;;; ---------------------------------------------------------------------------
;;; Reading the results
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0
  "A fresh correlation token per call, so two calls never share one.")

(defun call (ctx name arguments &optional agent)
  "Execute one resource call as AGENT, answering the materialized result."
  (tool-runtime-execute
   (registry-of ctx)
   (list* :call-id (format nil "resource-test-~d" (incf *call-counter*))
          :name name
          :arguments arguments
          :signal (make-abort-signal)
          (when agent (list :agent agent)))))

(defun text-of (result)
  "The concatenated text of every content block RESULT carries."
  (format nil "~{~a~}"
          (loop for block across (getf result :content)
                collect (getf block :text))))

(defun error-code-of (result)
  "The structured code of a failed RESULT, or NIL."
  (getf (getf (getf result :error) :info) :code))

(defun sorted-resource-names ()
  "The three resource tool names, ascending."
  (sort (coerce +resource-tool-names+ 'list) #'string<))

(defun visible-resource-tools (ctx &optional agent)
  "The resource tool names visible to AGENT, ascending."
  (sort (loop for schema across (tool-runtime-schemas (registry-of ctx) agent)
              for name = (getf schema :name)
              when (find name +resource-tool-names+ :test #'equal)
                collect name)
        #'string<))

(defun prompt-text (ctx &optional agent)
  "The rendered prompt assembled for AGENT, or for the global view."
  (render-prompt (system-prompt-assemble (prompts-of ctx) ctx
                                         (if agent (list :scope agent) '()))))

;;; ---------------------------------------------------------------------------
;;; A recording provider
;;; ---------------------------------------------------------------------------
;;; `vi.fn()' has no counterpart, so a case builds one of these and passes
;;; PROVIDER-FN's answer as the provider.  Each call records the request and the
;;; execution as a pair, which is what the original reads `calls[i][0]' and
;;; `calls[i][1]' for.

(defstruct (resource-provider (:constructor make-resource-provider))
  ;; (request . exec) per call, most recent first.
  (calls '())
  (value nil)
  (failure nil))

(defun provider-fn (provider)
  "PROVIDER as the function the runtime calls."
  (lambda (request exec)
    (push (cons request exec) (resource-provider-calls provider))
    (let ((failure (resource-provider-failure provider)))
      (when failure (error failure)))
    (resource-provider-value provider)))

(defun provider-requests (provider)
  "PROVIDER's recorded requests, oldest first."
  (mapcar #'car (reverse (resource-provider-calls provider))))

(defun provider-execs (provider)
  "PROVIDER's recorded executions, oldest first."
  (mapcar #'cdr (reverse (resource-provider-calls provider))))

(defun provider-call-count (provider)
  "How many times PROVIDER was called."
  (length (resource-provider-calls provider)))

(defun signals-p (thunk)
  "Whether calling THUNK signals an ERROR."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (declare (ignore condition)) t)))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test omits-every-mcp-contribution-with-no-servers
  "With no configured server the tools, the prompt section, and the operations are
all absent."
  (let ((ctx (mounted)))
    (is (null (visible-resource-tools ctx)))
    (is (not (search "mcp" (prompt-text ctx))))
    (dolist (name (coerce +resource-tool-names+ 'list))
      (is (null (tool-runtime-get (registry-of ctx) name)))
      (let ((result (call ctx name (list "server" "missing" "uri" "docs://text"))))
        (is (getf result :is-error))
        (is (equal +unknown-tool-code+ (error-code-of result)))))))

(test keeps-shared-tools-until-the-last-provider-unloads-and-accepts-a-replacement
  "Two owners share one set of tools; the last owner's unload withdraws them, and a
direct registration replaces them."
  (let* ((ctx (mounted))
         (provider (make-resource-provider :value (list "resources" #())))
         (first (owner-plugin ctx "first" (provider-fn provider)))
         (second (owner-plugin ctx "second" (provider-fn provider))))
    (is (equal (sorted-resource-names) (visible-resource-tools ctx)))
    (fiber-dispose first)
    (is (equal (sorted-resource-names) (visible-resource-tools ctx)))
    (is (not (getf (call ctx "list_mcp_resources" (list "server" "second")) :is-error)))
    (fiber-dispose second)
    (is (null (visible-resource-tools ctx)))
    (is (not (search "MCP resource servers" (prompt-text ctx))))

    (let ((remove (register ctx "second" (provider-fn provider))))
      (is (equal (sorted-resource-names) (visible-resource-tools ctx)))
      (funcall remove)
      (is (null (visible-resource-tools ctx)))
      (funcall remove)
      (is (null (visible-resource-tools ctx)))
      (let ((replace (register ctx "second" (provider-fn provider))))
        (is (equal (sorted-resource-names) (visible-resource-tools ctx)))
        (funcall replace)
        (is (null (visible-resource-tools ctx)))))))

(test shares-scoped-tools-across-independent-provider-owners
  "Two owners of one scope keep the tools alive across either disposal order."
  (dolist (reverse '(nil t))
    (let* ((ctx (mounted))
           (owner (list :owner))
           (provider (make-resource-provider :value (list "resources" #())))
           (providers (list (cons "first" (owner-plugin ctx "first" (provider-fn provider) owner))
                            (cons "second" (owner-plugin ctx "second" (provider-fn provider) owner))))
           (ordered (if reverse (reverse providers) providers)))
      (fiber-dispose (cdr (first ordered)))
      (is (equal (sorted-resource-names) (visible-resource-tools ctx owner)))
      (is (not (getf (call ctx "list_mcp_resources"
                           (list "server" (car (second ordered))) owner)
                     :is-error)))
      (fiber-dispose (cdr (second ordered)))
      (is (null (visible-resource-tools ctx owner))))))

(test exposes-a-scoped-server-only-to-its-owner-and-descendants-and-falls-back
  "A scoped server reaches its owner and descendants only, and a global server of
the same name serves everyone else."
  (let* ((ctx (mounted))
         (owner (list :owner))
         (child (list :child))
         (sibling (list :sibling))
         (local (make-resource-provider :value (list "resources" #())))
         (global (make-resource-provider :value (list "resources" #()))))
    (bind-scope-parent child owner)
    (let* ((scoped (create-scope ctx owner))
           (remove-local (register ctx "docs" (provider-fn local) (scope-ctx scoped))))
      (dolist (agent (list owner child))
        (is (equal (sorted-resource-names) (visible-resource-tools ctx agent)))
        (is (not (getf (call ctx "list_mcp_resources" (list "server" "docs") agent)
                       :is-error))))
      (dolist (agent (list nil sibling))
        (is (null (visible-resource-tools ctx agent)))
        (is (not (search "MCP resource servers" (prompt-text ctx agent))))
        (let ((result (call ctx "list_mcp_resources" (list "server" "docs") agent)))
          (is (getf result :is-error))
          (is (equal +unknown-tool-code+ (error-code-of result)))))

      (let ((remove-global (register ctx "docs" (provider-fn global))))
        (funcall remove-local)
        (is (equal (sorted-resource-names) (visible-resource-tools ctx child)))
        (call ctx "list_mcp_resources" (list "server" "docs") child)
        (is (= 2 (provider-call-count local)))
        (is (= 1 (provider-call-count global)))
        (funcall remove-global)
        (is (null (visible-resource-tools ctx owner)))
        (is (null (visible-resource-tools ctx child)))
        (register ctx "docs" (provider-fn local) (scope-ctx scoped))
        (is (equal (sorted-resource-names) (visible-resource-tools ctx owner)))
        (scope-dispose scoped)
        (is (null (visible-resource-tools ctx owner)))))))

(test disposes-a-scoped-providers-tools-with-its-scope
  "A scope's disposal withdraws the provider and, with it, the shared tools.

This is the synchronous reading of the original's async-teardown ordering case; see
the file header."
  (let* ((ctx (mounted))
         (owner (list :owner))
         (scoped (create-scope ctx owner)))
    (register ctx "docs" (provider-fn (make-resource-provider :value (list "resources" #())))
              (scope-ctx scoped))
    (is (equal (sorted-resource-names) (visible-resource-tools ctx owner)))
    (scope-dispose scoped)
    (is (null (visible-resource-tools ctx owner)))))

(test retains-tools-for-a-configured-provider-while-its-requests-fail
  "A configured server keeps its tools and its prompt entry while its operations
fail."
  (let* ((ctx (mounted))
         (provider (make-resource-provider :failure "MCP server disconnected")))
    (register ctx "docs" (provider-fn provider))
    (is (getf (call ctx "list_mcp_resources" (list "server" "docs")) :is-error))
    (is (equal (sorted-resource-names) (visible-resource-tools ctx)))
    (is (search "server argument: [\"docs\"]" (prompt-text ctx)))))

(test rolls-back-a-partial-shared-tool-registration
  "A conflicting tool name makes the whole tool registration fail, leaving neither
tools nor prompt entry behind, in the global and the scoped case alike."
  (dolist (scoped '(nil t))
    (let* ((ctx (mounted))
           (owner (list :owner))
           (registration-ctx (if scoped (scope-ctx (create-scope ctx owner)) ctx))
           (view (if scoped owner nil)))
      (let ((remove-conflict
              (tool-runtime-register
               (registry-of ctx) registration-ctx
               (define-tool
                 (list :name "list_mcp_resource_templates"
                       :description "Conflicting tool."
                       :parameters (list "server" (list "type" "string"))
                       :output (list :schema (list "type" "null")
                                     :render (lambda (args value)
                                               (declare (ignore args value))
                                               (vector)))
                       :execute (lambda (args exec)
                                  (declare (ignore args exec))
                                  'null))))))
        (is (signals-p
             (lambda ()
               (register ctx "docs"
                         (provider-fn (make-resource-provider
                                       :value (list "resources" #())))
                         registration-ctx))))
        (is (null (tool-runtime-get (registry-of ctx) "list_mcp_resources" view)))
        (is (not (search "MCP resource servers" (prompt-text ctx view))))
        (funcall remove-conflict)
        (register ctx "docs"
                  (provider-fn (make-resource-provider :value (list "resources" #())))
                  registration-ctx)
        (is (equal (sorted-resource-names) (visible-resource-tools ctx view)))))))

(test publishes-explicit-server-names-without-requiring-server-tools-or-instructions
  "The prompt names the registered servers literally, with no interpolation."
  (let ((ctx (mounted)))
    (is (not (search "MCP resource servers" (prompt-text ctx))))
    (register ctx "docs{{literal}}"
              (provider-fn (make-resource-provider :value (list "resources" #()))))
    (let ((prompt (prompt-text ctx)))
      (is (search "MCP resource servers" prompt))
      (is (search "server argument: [\"docs{{literal}}\"]" prompt)))))

(test lists-only-caller-visible-names-and-withdraws-disposed-providers-from-the-prompt
  "Each scope's prompt lists only the names it can see, and a disposed provider
leaves the prompt."
  (let* ((ctx (mounted))
         (owner (list :owner))
         (other (list :other))
         (provider (provider-fn (make-resource-provider :value (list "resources" #())))))
    (let ((dispose-global (register ctx "docs" provider)))
      (let ((fiber (context-plugin
                    ctx
                    (lambda (inner config)
                      (declare (ignore config))
                      (let ((scoped (create-scope inner owner)))
                        (register inner "docs" provider (scope-ctx scoped))
                        (register inner "private" provider (scope-ctx scoped)))))))
        (is (search "server argument: [\"docs\",\"private\"]" (prompt-text ctx owner)))
        (is (search "server argument: [\"docs\"]" (prompt-text ctx other)))
        (fiber-dispose fiber)
        (is (search "server argument: [\"docs\"]" (prompt-text ctx owner)))
        (funcall dispose-global)
        (is (not (search "MCP resource servers" (prompt-text ctx))))))))

(test withdraws-all-shared-tools-and-server-name-context-when-its-service-unloads
  "Unloading the native service withdraws the tools and the prompt section."
  (let* ((ctx (services-context))
         (fiber (mount-mcp-resources ctx)))
    (register ctx "docs" (provider-fn (make-resource-provider :value (list "resources" #()))))
    (is (search "MCP resource servers" (prompt-text ctx)))
    (fiber-dispose fiber)
    (dolist (name (coerce +resource-tool-names+ 'list))
      (is (null (tool-runtime-get (registry-of ctx) name))))
    (is (not (search "MCP resource servers" (prompt-text ctx))))))

(test routes-all-three-operations-with-the-explicit-server-and-opaque-parameters
  "Every operation carries the exact request the original sends, and the caller's
signal reaches the provider."
  (let* ((ctx (mounted))
         (provider (make-resource-provider
                    :value (list "resources" #() "nextCursor" "next-page"))))
    (register ctx "docs" (provider-fn provider))
    (is (not (getf (call ctx "list_mcp_resources" (list "server" "docs" "cursor" "page-2"))
                   :is-error)))
    (is (equal (list :method "resources/list" :cursor "page-2")
               (first (provider-requests provider))))
    (is (not (getf (call ctx "list_mcp_resource_templates" (list "server" "docs"))
                   :is-error)))
    (is (equal (list :method "resources/templates/list")
               (second (provider-requests provider))))
    (is (not (getf (call ctx "read_mcp_resource"
                         (list "server" "docs" "uri" "docs://guide"))
                   :is-error)))
    (is (equal (list :method "resources/read" :uri "docs://guide")
               (third (provider-requests provider))))
    (is (not (null (execution-signal (third (provider-execs provider))))))
    (is (not (getf (call ctx "list_mcp_resource_templates"
                         (list "server" "docs" "cursor" "template-page"))
                   :is-error)))
    (is (equal (list :method "resources/templates/list" :cursor "template-page")
               (fourth (provider-requests provider))))))

(test keeps-binary-bytes-programmatic-while-projecting-text-uri-and-server-attribution
  "The canonical value keeps the base64 blob; the model-facing content describes it."
  (let* ((ctx (mounted))
         (value (list "contents"
                      (vector (list "uri" "docs://text" "mimeType" "text/plain"
                                    "text" "Read this guide.")
                              (list "uri" "docs://binary"
                                    "mimeType" "application/octet-stream"
                                    "blob" "AQIDBA==")))))
    (register ctx "docs" (provider-fn (make-resource-provider :value value)))
    (let ((result (call ctx "read_mcp_resource"
                        (list "server" "docs" "uri" "docs://text"))))
      (is (not (getf result :is-error)))
      (is (deep-equal-json value (getf result :value)))
      (is (deep-equal-json
           (vector (list :type :text
                         :text (concatenate
                                'string
                                "MCP server: docs" (string #\Newline)
                                "{\"contents\":[{\"uri\":\"docs://text\","
                                "\"mimeType\":\"text/plain\","
                                "\"text\":\"Read this guide.\"},"
                                "{\"uri\":\"docs://binary\","
                                "\"mimeType\":\"application/octet-stream\","
                                "\"blob\":\"[binary resource: 8 base64 characters; available to programmatic callers]\"}]}")))
           (getf result :content)))
      (is (not (search "AQIDBA==" (text-of result)))))))

(test rejects-missing-parameters-and-unavailable-servers-before-dispatch
  "A missing required argument and an out-of-scope server both fail, the latter
without reaching any connection."
  (let ((ctx (mounted)))
    (register ctx "docs" (provider-fn (make-resource-provider :value (list "resources" #()))))
    (is (getf (call ctx "read_mcp_resource" (list "uri" "docs://text")) :is-error))
    (let ((result (call ctx "read_mcp_resource"
                        (list "server" "missing" "uri" "docs://text"))))
      (is (getf result :is-error))
      (is (search "unavailable in this agent" (text-of result))))))

(test resolves-scoped-providers-and-removes-only-the-disposed-registration
  "A scoped server shadows the global one until it is disposed, and a duplicate in
one scope is refused."
  (let* ((ctx (mounted))
         (global (make-resource-provider :value (list "contents" #())))
         (local (make-resource-provider :value (list "contents" #())))
         (owner (list :owner))
         (other (list :other))
         (dispose nil))
    (register ctx "docs" (provider-fn global))
    (context-plugin
     ctx
     (lambda (inner config)
       (declare (ignore config))
       (let ((scoped (create-scope inner owner)))
         (setf dispose (register inner "docs" (provider-fn local) (scope-ctx scoped)))
         (is (signals-p
              (lambda ()
                (register inner "docs" (provider-fn local) (scope-ctx scoped))))))))
    (call ctx "list_mcp_resources" (list "server" "docs") owner)
    (is (= 1 (provider-call-count local)))
    (call ctx "list_mcp_resources" (list "server" "docs") other)
    (is (= 1 (provider-call-count global)))
    (funcall dispose)
    (call ctx "list_mcp_resources" (list "server" "docs") owner)
    (is (= 2 (provider-call-count global)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests mcp-resources-suite "Harness MCP resources suite Common Lisp port")
