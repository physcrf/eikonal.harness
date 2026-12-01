;;;; index.lisp --- the skill tool, its catalog, and the invocation gesture
;;;;
;;;; Port of `packages/skill/tool-skill/src/index.ts': registers the model-facing
;;;; `skill' loader, publishes the durable session skill catalog on the step that
;;;; resolves that exact registration, and turns a user's `/name' gesture into
;;;; injected instructions.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The step listeners are ordinary closures over a synchronous registry
;;;;     The original awaits `ctx.skills.get' and `snapshot' inside the
;;;;     waterfall; the port's registry is synchronous, so the same work runs
;;;;     inline.  `signal.throwIfAborted()' is kept at each of its original
;;;;     sites, and re-signals the caller's reason rather than a wrapper.
;;;;   The catalog's identity comparison reads this port's message shape
;;;;     `message.id', `message.source.kind' and the entry list are the same
;;;;     facts the original reads; the port reads them with `message-id',
;;;;     `message-source-kind' and keyword-keyed entries, which is how every
;;;;     ported module spells a source.
;;;;   The tool definition is kept as the registered object
;;;;     The original compares `ctx.tools.get(name, agent) === skillTool'.  The
;;;;     port compares the definition object `define-tool' answered against the
;;;;     one `tool-runtime-get' resolves, which is the same identity test — see
;;;;     EIKONAL.HARNESS.FS.TOOL-FS-SEARCH's direct-call seam, which relies on it too.
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     TOOL-SKILL-SERVICE: the tool registry, the skill registry, and the agent
;;;;     registry are constructor arguments, and the registration context is the
;;;;     instance's own slot, so no body or listener resolves a service through
;;;;     `cordis:context-get'.  ACTIVATE resolves the configuration and keeps every
;;;;     disposer; DEACTIVATE withdraws them in reverse.
;;;;   The configuration is resolved by the service, not by the plugin channel
;;;;     `defplugin-class :config' ran VALIDATE-CONFIG before activation.  Here
;;;;     RESOLVE-TOOL-SKILL-CONFIG is that validation, called from
;;;;     REGISTER-TOOL-SKILL so an unusable description bound registers nothing.

(in-package #:eikonal.harness.native.tool-skill)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-skill-name+ "tool-skill"
  :test #'equalp
  :documentation "The module's diagnostic name, as the original's `name' export spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +tool-skill-inject+ (list +agents-service-name+
                                                 +tool-runtime-service-name+
                                                 +skills-service-name+)
  :test #'equalp
  :documentation "The services the original plugin declared, in its own order.

The native service takes the three instances as constructor arguments; this
constant is the row's dependency spelling.  The tool and the two step listeners
read the tool and skill registries directly, and the composition supplies the
declared agent registry alongside them.")

(alexandria:define-constant +tool-name+ "skill"
  :test #'equalp
  :documentation "The model-facing tool this module registers.")

(defparameter +tool-description+
  (concatenate 'string
               "Load the full instructions for an available skill. Call this with the exact"
               " skill name from the session skill catalog before acting on a task that names"
               " or clearly matches that skill.")
  "What the tool tells the model it does.")

(alexandria:define-constant +name-parameter-description+ "The exact skill name from the available skills list."
  :test #'equalp
  :documentation "What the tool's one parameter tells the model to supply.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :catalog-description-max-length
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-catalog-description-max-length+)))
  "The module's configuration shape: the catalog description bound.")

(defun validate-config (config)
  "Validate CONFIG against the module's schema.

Answers `(VALUES OUTPUT NIL)' or `(VALUES NIL ISSUES)', the shape the original's
exported validator answers and the shape a Cordis configuration channel consumes;
RESOLVE-TOOL-SKILL-CONFIG is the native service's entry point."
  (schemastery:schema-validate +config-schema+ config))

(defun %assert-positive-integer (name value &optional (minimum 1))
  "Refuse VALUE when it is not an integer at or above MINIMUM, naming NAME."
  (unless (and (integerp value) (>= value minimum))
    (error 'tool-skill-config-error :name name :minimum minimum :value value))
  value)

(defun resolve-tool-skill-config (config)
  "Validate CONFIG and answer the deployment plist the module registers under.

A missing `catalog-description-max-length' takes the schema's default, and the
cross-field check the schema cannot state — the bound must leave room for the
ellipsis — refuses anything below three.  Configuration is resolved before a
single registration, so a refused bound leaves the registries untouched."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    (let ((max-length (or (getf value :catalog-description-max-length)
                          +default-catalog-description-max-length+)))
      (%assert-positive-integer "catalogDescriptionMaxLength" max-length 3)
      (list :catalog-description-max-length max-length))))

;;; ---------------------------------------------------------------------------
;;; Reading what a tool call and a tool result carry
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in the JSON object OBJECT, or NIL when absent."
  (json-object-field object name))

(defun %resource-base-value (base)
  "BASE as the output's JSON object."
  (ecase (skill-resource-base-kind base)
    (:directory (list "kind" "directory" "path" (skill-resource-base-path base)))
    (:url (list "kind" "url" "url" (skill-resource-base-url base)))
    (:opaque (list "kind" "opaque" "description" (skill-resource-base-description base)))))

(defun %resource-base-from-value (value)
  "VALUE as a resource base, or NIL when it names no kind this build knows."
  (let ((kind (%field value "kind")))
    (cond ((equal kind "directory") (make-skill-directory-base (%field value "path")))
          ((equal kind "url") (make-skill-url-base (%field value "url")))
          ((equal kind "opaque") (make-skill-opaque-base (%field value "description")))
          (t nil))))

(defun %value-as-definition (value)
  "The tool result VALUE as the definition RENDER-SKILL-CONTENT reads.

The render seam is handed the JSON object the output schema validated, so the two
members SCHEMA and CONTENT come from a value rather than from a registry record."
  (let ((base (%field value "resourceBase")))
    (make-skill-definition
     :name (%field value "name")
     :provider (%field value "provider")
     :resource-base (and base (%resource-base-from-value base))
     :content (%field value "content"))))

;;; ---------------------------------------------------------------------------
;;; The tool's schema
;;; ---------------------------------------------------------------------------

(defun %resource-base-schema ()
  "The output's `resourceBase' member: an exact-one union over the three kinds."
  (list "oneOf"
        (vector (list "type" "object" "additionalProperties" nil
                      "properties" (list "kind" (list "type" "string" "required" t
                                                      "const" "directory")
                                         "path" (list "type" "string" "required" t)))
                (list "type" "object" "additionalProperties" nil
                      "properties" (list "kind" (list "type" "string" "required" t
                                                      "const" "url")
                                         "url" (list "type" "string" "required" t)))
                (list "type" "object" "additionalProperties" nil
                      "properties" (list "kind" (list "type" "string" "required" t
                                                      "const" "opaque")
                                         "description" (list "type" "string"
                                                             "required" t))))))

(defun %parameters-spec ()
  "The `skill' tool's argument contract, as the author value-schema DSL spells it."
  (list "name" (list "type" "string" "required" t
                     "description" +name-parameter-description+)))

(defun %output-schema-spec ()
  "The `skill' tool's result contract, as the author value-schema DSL spells it."
  (list "type" "object"
        "additionalProperties" nil
        "properties" (list "name" (list "type" "string" "required" t)
                           "provider" (list "type" "string" "required" t)
                           "resourceBase" (%resource-base-schema)
                           "content" (list "type" "string" "required" t))))

;;; ---------------------------------------------------------------------------
;;; The tool's body
;;; ---------------------------------------------------------------------------

(defun %agent-cwd (agent)
  "AGENT's session working directory, or NIL without an agent."
  (and agent (session-header-cwd (session-header (agent-session agent)))))

(defun %lookup-options (agent signal)
  "The registry lookup one step resolves through AGENT.

The agent is its own scope key, so the lookup resolves the layered registry
exactly as this agent's composition sees it."
  (list :cwd (%agent-cwd agent) :signal signal :scope agent))

(defun %execute (registry args exec)
  "Load the skill the call named, as the output schema's object."
  (let ((name (%field args "name")))
    (unless (skill-name-p name)
      (error 'invalid-skill-argument-error :name name))
    (let* ((agent (execution-agent exec))
           (lookup (%lookup-options agent (execution-signal exec)))
           (summary (find name (skill-registry-list registry lookup)
                          :key #'skill-summary-name :test #'equal)))
      ;; The summary is checked before the body is loaded, so a refusal costs no
      ;; provider work; the definition is checked again because the two lookups
      ;; resolve independently and a provider may have changed its answer.
      (unless summary
        (error 'unknown-skill-error :name name))
      (unless (skill-model-invocable-p summary)
        (error 'skill-not-model-invocable-error :name name))
      (let ((skill (skill-registry-get registry name lookup)))
        (unless skill
          (error 'unknown-skill-error :name name))
        (unless (skill-model-invocable-p skill)
          (error 'skill-not-model-invocable-error :name name))
        (let ((base (skill-summary-resource-base skill)))
          (append (list "name" (skill-summary-name skill)
                        "provider" (skill-summary-provider skill))
                  (when base (list "resourceBase" (%resource-base-value base)))
                  (list "content" (skill-definition-content skill))))))))

(define-tool skill
    (:name +tool-name+
     :slots ((registry)))
  ()
  (%execute (skill-tool-registry tool) (tool-argument-raw args) exec))

(defun skill-tool-definition (registry)
  "Build the registry-ready `skill' definition over REGISTRY."
  (tool-definition-plist
   (make-skill-tool
    :registry registry
    :name +tool-name+
    :description +tool-description+
    :parameters (%parameters-spec)
    :output (list :schema (%output-schema-spec)
                  :render (lambda (args value)
                            (declare (ignore args))
                            (vector (list :type :text
                                          :text (render-skill-content
                                                 (%value-as-definition value))))))
    :present-call (lambda (args)
                    (list :card :generic
                          :title (format nil "Load skill ~a" (%field args "name"))
                          :kind :read
                          :raw-input (%field args "name"))))))

;;; ---------------------------------------------------------------------------
;;; Rebuilding a step decision
;;; ---------------------------------------------------------------------------

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when SIGNAL has already aborted."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error 'tool-skill-aborted-error :reason (princ-to-string reason))))))

(defun %decision-with-messages (decision messages)
  "DECISION with its claimed batch replaced by MESSAGES."
  (list* :messages messages
         (loop for (key value) on decision by #'cddr
               unless (eq key :messages) append (list key value))))

(defun %messages-without (messages id)
  "MESSAGES without the message carrying ID, as a vector."
  (coerce (remove id messages :key #'message-id :test #'equal) 'vector))

(defun %messages-replacing (messages id replacement)
  "MESSAGES with the message carrying ID exchanged for REPLACEMENT, as a vector."
  (coerce (substitute-if replacement (lambda (message) (equal id (message-id message)))
                         messages)
          'vector))

;;; ---------------------------------------------------------------------------
;;; The user-explicit invocation gesture
;;; ---------------------------------------------------------------------------

(defun %gesture-listener (registry)
  "The pre-step listener that turns claimed `/name' gestures into instructions.

A claimed user message whose text carries `/<name>' naming a user-invocable skill
is a deterministic load gesture.  The rendered body enters this step as injected
`instructions'-form context appended after every other injection — background
first (workspace rules, runtime policy, the catalog), the material the model must
act on last, closest to its answer.  Registration order makes that placement
deterministic: this listener registers before the catalog listener, so the
waterfall hands it the catalog-bearing list to extend.

Only `:USER' sources are scanned — external text cannot forge the gesture — and
a token naming no user-invocable skill stays ordinary prose.  This is the only
entry point for a skill whose policy forbids model invocation; the catalog and
the `skill' tool never see one."
  (lambda (payload next)
    (let ((decision (funcall next))
          (signal (getf payload :signal))
          (agent (getf payload :agent)))
      (if (eq (getf decision :kind) :reject)
          decision
          (let ((names (invoked-skill-names (getf decision :messages))))
            (if (null names)
                decision
                (progn
                  (%throw-if-aborted signal)
                  (let ((lookup (%lookup-options agent signal))
                        (injections '()))
                    (dolist (name names)
                      (let ((skill (skill-registry-get registry name lookup)))
                        (%throw-if-aborted signal)
                        ;; The check sits on the loaded definition: a single
                        ;; lookup produces what is actually injected, so a name
                        ;; that stopped resolving mid-walk injects nothing.
                        (when (and skill (skill-user-invocable-p skill))
                          (setf injections
                                (append injections
                                        (list
                                         (create-user-message
                                          (vector (list :type :text
                                                        :text (render-skill-content skill)))
                                          (skill-invocation-source name))))))))
                    (if (null injections)
                        decision
                        (%decision-with-messages
                         decision
                         (concatenate 'vector
                                      (getf decision :messages)
                                      (coerce injections 'vector))))))))))))

;;; ---------------------------------------------------------------------------
;;; The durable session catalog
;;; ---------------------------------------------------------------------------

(defun %publish-catalog (decision agent entries digest)
  "DECISION with its catalog brought up to date for ENTRIES and DIGEST.

Answers DECISION unchanged when the model already holds this catalog, drops a
redundant one, and otherwise appends a first catalog or exchanges the one this
session published for a replacement."
  (multiple-value-bind (existing existing-entries)
      (%catalog-message-in (getf decision :messages))
    (let ((history (%catalog-history agent))
          (messages (getf decision :messages)))
      (flet ((without-existing ()
               (if existing
                   (%decision-with-messages decision (%messages-without messages
                                                                       (message-id existing)))
                   decision)))
        (cond ((equal (getf history :visible-digest) digest)
               (without-existing))
              ((and existing
                    (equal (digest-catalog-entries existing-entries) digest))
               decision)
              ((and (not (getf history :published))
                    (zerop (length entries)))
               (without-existing))
              (t
               (let ((catalog (if (getf history :published)
                                  (render-catalog-update entries)
                                  (render-catalog-message entries))))
                 (if existing
                     (%decision-with-messages
                      decision
                      (%messages-replacing messages (message-id existing) catalog))
                     (%decision-with-messages
                      decision
                      (concatenate 'vector messages (vector catalog)))))))))))

(defun %catalog-listener (tools registry tool max-length)
  "The pre-step listener that publishes this session's skill catalog.

Registered after the tool so reverse teardown removes the guidance first, and
matched by exact definition identity so a scoped shadow merely named `skill'
cannot inherit this catalog.  The comparison is against the definition this
plugin registered, not against a lookup of its own name: a registration files
into the calling context's scope, so a plugin mounted inside an agent preset
registers for that agent alone and an unscoped lookup correctly finds nothing."
  (lambda (payload next)
    (let ((decision (funcall next))
          (signal (getf payload :signal))
          (agent (getf payload :agent)))
      (if (eq (getf decision :kind) :reject)
          decision
          (progn
            (%throw-if-aborted signal)
            (let* ((visible (eq (tool-runtime-get tools +tool-name+ agent) tool))
                   (snapshot (and visible
                                  (skill-registry-snapshot registry
                                                           (%lookup-options agent signal))))
                   (complete (if snapshot
                                 (skill-catalog-snapshot-complete snapshot)
                                 t))
                   (skills (if snapshot
                               (remove-if-not #'skill-model-invocable-p
                                              (skill-catalog-snapshot-skills snapshot))
                               (vector))))
              (%throw-if-aborted signal)
              ;; An incomplete snapshot is never published: a catalog built from
              ;; partial discovery would drop a skill the model still needs.
              (if (not complete)
                  decision
                  (let ((entries (catalog-source-entries skills max-length)))
                    (%publish-catalog decision agent entries
                                      (digest-catalog-entries entries))))))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-tool-skill (ctx services config)
  "Register the `skill' tool and its two step listeners in CTX.

CTX is the registration context; SERVICES is the plist of the agent registry,
the tool registry, and the skill registry instances the composition supplies, so
the module never looks a service up.  Answers the disposers, in registration
order, that withdraw everything this call started.

The configuration is resolved first, so a deployment with an unusable catalog
description bound registers nothing at all."
  (dolist (key '(:agents :tools :skills))
    (unless (getf services key)
      (error "tool-skill: the ~a service was not supplied" key)))
  (let* ((resolved (resolve-tool-skill-config config))
         (max-length (getf resolved :catalog-description-max-length))
         (tools (getf services :tools))
         (registry (getf services :skills))
         (tool (skill-tool-definition registry)))
    ;; The tool registers first, so reverse teardown removes the catalog and
    ;; gesture listeners before the registration they name.
    (list
     (tool-runtime-register tools ctx tool)
     ;; The gesture listener next, so the waterfall hands it the
     ;; catalog-bearing list to extend.
     (cordis:context-on ctx 'agent/pre-step (%gesture-listener registry))
     (cordis:context-on ctx 'agent/pre-step
                        (%catalog-listener tools registry tool max-length)))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service tool-skill-service
    (:documentation
     "The model-facing skill loader, its durable session catalog, and the `/name'
invocation gesture.

CONTEXT is the registration context; SERVICES is the plist of the agent registry,
the tool registry, and the skill registry instances the composition supplies, so
the module never looks a service up.  ACTIVATE resolves the configuration and
keeps every registration's disposer; DEACTIVATE withdraws them in reverse
order.")
  ((context :initarg :context :reader tool-skill-service-context)
   (services :initarg :services :reader tool-skill-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-skill-service-configuration)
   (disposers :initform '() :accessor tool-skill-service-disposers)))

(defmethod activate ((service tool-skill-service))
  "Register the `skill' tool, its session catalog, and the invocation gesture.

The configuration is resolved first, so a deployment with an unusable
description bound registers nothing at all."
  (setf (tool-skill-service-disposers service)
        (register-tool-skill (tool-skill-service-context service)
                             (tool-skill-service-services service)
                             (tool-skill-service-configuration service)))
  service)

(defmethod deactivate ((service tool-skill-service))
  (dolist (dispose (reverse (tool-skill-service-disposers service)))
    (funcall dispose))
  (setf (tool-skill-service-disposers service) '())
  (values))
