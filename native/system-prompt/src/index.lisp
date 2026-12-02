;;;; index.lisp --- ordered prompt sections, runtime context, tools, and variables
;;;;
;;;; Port of @deepseek-ai/dsh-system-prompt (src/index.ts).
;;;;
;;;; The registry a model step reads its system prompt from.  Global and scoped
;;;; contributions are merged (a nearer scope shadows a name), ordered by a
;;;; centrally allocated placement, and rendered into the two model-facing texts:
;;;; the prompt itself and the runtime-context snapshot.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `assemble()' is synchronous
;;;;     Upstream is `async' because its waterfall awaits each listener.  A Common
;;;;     Lisp listener answers a value rather than a promise, so the assembly is
;;;;     returned directly and a listener's failure travels as a condition through
;;;;     the waterfall's caller, which is where the original's rejection lands too.
;;;;   Every entry point takes the registering context
;;;;     The original reads `this.ctx', which Cordis' traceable proxy rebinds to
;;;;     the caller, so `scope.ctx.systemPrompt.section(…)' registers in that
;;;;     scope's layer and unloading the scope withdraws it.  There is no proxy
;;;;     here, so the context is an explicit argument — the convention
;;;;     EIKONAL.HARNESS.CORE.SESSION, EIKONAL.HARNESS.SETTINGS.SETTINGS, and EIKONAL.HARNESS.LLM.LLM follow.
;;;;     ASSEMBLE takes it for the same reason: it is the dispatch point of the
;;;;     `system-prompt/assemble' waterfall.
;;;;   A placement name is a keyword
;;;;     `SECTION_ORDERS' and `CONTEXT_ORDERS' are closed vocabularies this module
;;;;     owns, and a keyword is this port's spelling for one: the names are
;;;;     hyphenated as every other name in this port is (`TOOL_WEB_SEARCH' is
;;;;     `:TOOL-WEB-SEARCH').  A section's own NAME stays the caller's string, as
;;;;     the original's is.
;;;;   The assembly's three arrays are adjustable vectors with fill pointers
;;;;     A waterfall listener appends to them (`assembly.sections.push(…)'), and a
;;;;     Common Lisp vector cannot grow unless it is adjustable.
;;;;   Variables are a plist keyed by keyword
;;;;     The original's object is keyed by the reference name, and a reference may
;;;;     be registered with no value for one assembly — so the pair (present,
;;;;     value) is what the renderer reads.  A plist key is always visible, so
;;;;     `member' answers presence and `getf' answers the value: exactly the
;;;;     original's `Object.hasOwn' plus `undefined'.  The reference name interns
;;;;     to its keyword, and the diagnostic renders the keyword back as its name.
;;;;   `Object.hasOwn' has no counterpart, and needs none
;;;;     It exists upstream so that `{{constructor}}' cannot reach
;;;;     `Object.prototype'.  A plist has no prototype chain to consult, so an
;;;;     unregistered reference is simply unknown — the same answer, for a reason
;;;;     this port does not have to defend against.
;;;;   The variable loop is live
;;;;     Upstream iterates a `Map', so a provider that registers a further
;;;;     variable while it runs is reached by the same loop.  A snapshot reader is
;;;;     repeated until no unvisited entry remains, which visits the same set in
;;;;     the same insertion order.  Tool providers are deliberately the other way
;;;;     round: the original spreads them into an array first, and so does this.
;;;;   `stable-sort' where the original's sort is stable
;;;;     JavaScript's `Array.sort' is stable, so two tools that share a name keep
;;;;     their collection order and two contexts that share a placement keep their
;;;;     merge order.  Common Lisp's `SORT' may not be stable, so the two places
;;;;     that depend on it use `STABLE-SORT'.
;;;;   `structuredClone(parameters)' is SNAPSHOT-JSON-VALUE
;;;;     Both take the detaching copy a tool provider's parameters need, so one
;;;;     assembly's mutations cannot reach the next one's.
;;;;   The change notification is dispatched from the registry's own context
;;;;     The original emits it through `this.ctx', which the proxy rebinds to the
;;;;     caller.  Its own documentation says the notification is unfiltered
;;;;     because a global change affects every scope, so it is emitted from the
;;;;     one context that has no scope of its own.
;;;;   A non-string text is refused where it is used
;;;;     Upstream's `invariant.ts' validates every assembly (non-empty unique
;;;;     names, string texts, valid variable names).  That companion belongs to
;;;;     `dsh-invariants', which this port records as not ported; the one check
;;;;     whose absence would silently drop a section is made in the renderers
;;;;     instead.  The rest are recorded in `log.md'.
;;;;   `signal' is carried, not interpreted
;;;;     `AssembleContext.signal' is a Web `AbortSignal' upstream and is never read
;;;;     by this package: it is handed to listeners, which is all this port does
;;;;     with it too.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' becomes SYSTEM-PROMPT, a plain DEFINE-SERVICE class
;;;;     that does NOT inherit `cordis:service': the adapter provides the instance
;;;;     under the consumer-visible key, and a framework service would be
;;;;     activated a second time by that provide.  The registration context, the
;;;;     configuration, and the change emitter are constructor arguments; no body
;;;;     resolves a service through `cordis:context-get'.  ACTIVATE registers the
;;;;     built-ins and keeps every disposer, and DEACTIVATE runs them in reverse.
;;;;     The legacy protocol is bridged both ways at the end of this file.
;;;;   The registration store is shared with the legacy package
;;;;     A layer aggregate is internal, not published, but it is the thing the
;;;;     legacy functions mutate and read.  The native service builds the same
;;;;     aggregate and names its two slots with the legacy accessors, so a legacy
;;;;     function on a native instance and a native function on a legacy instance
;;;;     reach one store; the alternative would be two stores that disagree.

(in-package #:eikonal.harness.native.system-prompt)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

;;; +SYSTEM-PROMPT-SERVICE-NAME+, +PERSONA-PREFIX-SECTION+,
;;; +PERSONA-SUFFIX-SECTION+, and +TOOL-ORDER-REST+ are imported from the legacy
;;; package and re-exported: the row's `:provide' alist maps this service onto the
;;; consumer-visible key, an agent preset shadows the deployment persona by
;;; naming the same section, and a deployment's tool order spells the same
;;; reserved marker, so both spellings must answer one object.

(alexandria:define-constant +section-orders+ '(:harness-identity -1000
    :deployment-persona-prefix 0
    :plan-policy 500
    :team-policy 600
    :ptc-only 800
    :file-reference 900
    :tool-bash 1000
    :tool-pwsh 1010
    :tool-read 1100
    :tool-write 1200
    :tool-edit 1300
    :tool-apply-patch 1350
    :tool-glob 1400
    :tool-grep 1500
    :tool-jobs 1600
    :tool-pty 1700
    :tool-web-search 2000
    :tool-web-fetch 2100
    :tool-lsp 2200
    :tool-session-query 2300
    :tool-goal 2400
    :tool-cordis 2500
    :tool-schedule 2550
    :tool-workflow 2600
    :tool-ralph 2700
    :tool-subagent 2800
    :tool-report 2900
    :tool-computer-use 3000
    :mcp-servers 3100
    :tools-sdk 5000
    :deliverable-file-references 9000
    :structured-output 9900
    ;; Local paths and endpoints follow reusable instructions.
    :harness-source 10000
    :web-surface 10100
    :deployment-persona-suffix 10200)
  :test #'equalp
  :documentation "The centrally allocated prompt-section placements.

The spacing is the contract: every placement is an integer, unique, and at least
ten away from its neighbour, so a section can be slotted between two of them.")

(alexandria:define-constant +context-orders+ '(:working-directory 100
    :sandbox-policy 110
    :approval-policy 115
    :subagent-delegation 120)
  :test #'equalp
  :documentation "The centrally allocated runtime-context placements.")

(defparameter +runtime-context-prefix+
  (concatenate 'string
               "Current runtime context. "
               "This snapshot supersedes earlier runtime-context snapshots."
               (string #\Newline) (string #\Newline))
  "The sentence every runtime-context snapshot opens with, and a blank line.")

(defparameter +variable-name-scanner+ (cl-ppcre:create-scanner "^[a-z][a-z0-9_]*$")
  "Valid variable names, as they are written between the braces.")

(defparameter +group-scanner+ (cl-ppcre:create-scanner "^\\{\\{([^{}]*)\\}\\}")
  "A complete `{{...}}` reference group at the scan position, validated after.")

;;; ---------------------------------------------------------------------------
;;; Interpolation
;;; ---------------------------------------------------------------------------

(defun %prompt-text (input kind)
  "INPUT's text, refusing anything that is not a string.

KIND names the input for the diagnostic.  The original's invariant companion
checks this on every assembly; that companion belongs to `dsh-invariants', which
this port does not have, so the check lives where the text is used — without it a
missing text would silently drop a section from the prompt."
  (let ((text (getf input :text)))
    (unless (stringp text)
      (error 'prompt-text-not-string-error
             :kind kind :name (getf input :name) :text text))
    text))

(defun %group-at (text open)
  "The complete `{{name}}` group starting at OPEN in TEXT.

Answers a cons of the reference name and the group's length, or NIL when no group
is complete there — either a brace inside it or no `}}` after it."
  (multiple-value-bind (matched end)
      (cl-ppcre:scan +group-scanner+ (subseq text open))
    (when matched
      (cons (subseq text (+ open 2) (- (+ open end) 2)) end))))

(defun %variable-key (name)
  "The plist key the variable NAME is stored under.

A name is a lowercase identifier; a keyword is this port's spelling for one, its
own name being its printed form, which is what `getf' reads and what the
diagnostic below renders back."
  (intern (string-upcase name) :keyword))

(defun %registered-variables (variables)
  "The registered variable names of VARIABLES, for a diagnostic."
  (let ((names (loop for (key) on variables by #'cddr
                     collect (string-downcase (symbol-name key)))))
    (if names (format nil "~{~a~^, ~}" names) "(none)")))

(defun %interpolate (input variables kind)
  "INPUT's text with its `{{variable}}` references resolved.

INPUT is an assembled section or context, and KIND names which for diagnostics.
References are strict: a malformed group that has a closing brace after it, an
unknown name, and a registered name with no value for this assembly all signal.
A lone `{{` with no later `}}` is literal prose, and a substituted value is never
scanned again."
  (let ((text (%prompt-text input kind))
        (name (getf input :name))
        (pieces '())
        (last 0))
    (loop for open = (search "{{" text :start2 last)
          while open
          do (let ((group (%group-at text open)))
               (if (null group)
                   (if (search "}}" text :start2 (+ open 2))
                       (error 'prompt-reference-not-complete-error
                              :preview (subseq text open (min (length text) (+ open 16)))
                              :kind kind
                              :name name)
                       (progn
                         (push (subseq text last (+ open 2)) pieces)
                         (setf last (+ open 2))))
                   (let ((reference (car group)))
                     (unless (cl-ppcre:scan +variable-name-scanner+ reference)
                       (error 'prompt-reference-name-invalid-error
                              :reference reference :kind kind :name name))
                     (let ((key (%variable-key reference)))
                       (unless (member key variables)
                         (error 'unknown-prompt-variable-error
                                :reference reference :kind kind :name name
                                :registered (%registered-variables variables)))
                       (let ((value (getf variables key)))
                         (when (null value)
                           (error 'prompt-variable-without-value-error
                                  :reference reference :kind kind :name name))
                         (push (subseq text last open) pieces)
                         (push value pieces)
                         (setf last (+ open (cdr group)))))))))
    (format nil "~{~a~}~a" (nreverse pieces) (subseq text last))))

(defun %literal-p (section)
  "Whether SECTION's text is preserved literally.

Read by key presence, not by value: the original tests `interpolate === false', so
a stated NIL preserves the text while an omitted key interpolates."
  (and (member :interpolate section) (null (getf section :interpolate))))

;;; ---------------------------------------------------------------------------
;;; Rendering
;;; ---------------------------------------------------------------------------

(defun render-prompt (assembly)
  "The rendered system prompt: sections interpolated, empty ones dropped, the rest
joined with blank lines.

Sections whose `:INTERPOLATE' is a stated NIL keep their literal text.  Answers
the empty string when every section is empty."
  (let ((texts '()))
    (loop for section across (getf assembly :sections)
          for text = (if (%literal-p section)
                         (%prompt-text section "section")
                         (%interpolate section (getf assembly :variables) "section"))
          unless (zerop (length text))
            do (push text texts))
    (format nil "~{~a~^~%~%~}" (nreverse texts))))

(defun join-context-sections (sections)
  "The model-facing snapshot text for an already-rendered SECTION list.

A caller that also needs the sections renders them once and joins here, so a
request does not interpolate every context twice."
  (let ((body (format nil "~{~a~^~%~%~}"
                      (map 'list (lambda (section) (getf section :text)) sections))))
    (if (zerop (length body))
        ""
        (concatenate 'string +runtime-context-prefix+ body))))

(defun render-context-sections (assembly)
  "The same snapshot, kept as the named contributions it was assembled from.

RENDER-CONTEXT-SNAPSHOT joins these for the model; a consumer that presents the
snapshot uses them to attribute each part to the subsystem that contributed it,
without re-splitting the joined prose.  One entry per context that rendered to
non-empty text."
  (let ((sections '()))
    (dolist (context (coerce (getf assembly :contexts) 'list))
      (let ((text (%interpolate context (getf assembly :variables) "context")))
        (unless (zerop (length text))
          (push (list :name (getf context :name) :text text) sections))))
    (coerce (nreverse sections) 'vector)))

(defun render-context-snapshot (assembly)
  "The complete dynamic context snapshot, or the empty string when no context is
active."
  (join-context-sections (render-context-sections assembly)))

;;; ---------------------------------------------------------------------------
;;; Ordering
;;; ---------------------------------------------------------------------------

(defun %tool-name (tool)
  "TOOL's model-facing name."
  (getf tool :name))

(defun %tool-name< (left right)
  "Code-unit name comparison — locale-independent, so the order is identical on
every machine."
  (string< (%tool-name left) (%tool-name right)))

(defun %section-before-p (left right)
  "Order prompt sections by their explicit placement, then deterministically by
name."
  (let ((left-order (getf left :order))
        (right-order (getf right :order)))
    (or (< left-order right-order)
        (and (= left-order right-order)
             (string< (getf left :name) (getf right :name))))))

(defun %context-before-p (left right)
  "Order runtime contexts by their explicit placement alone."
  (< (getf left :order) (getf right :order)))

(defun %known-tools (known-names)
  "The pre-restriction name universe, sorted, for a diagnostic."
  (let ((names (sort (loop for name being the hash-keys of known-names collect name)
                     #'string<)))
    (if names (format nil "~{~a~^, ~}" names) "(none)")))

(defun validate-tool-order (tool-order)
  "Validate TOOL-ORDER's duplicate names and its required rest marker.

Registered names are checked later, at assembly, because the plugins that register
tools have not loaded when the configuration is validated.  Answers TOOL-ORDER, or
NIL when it was omitted."
  (when tool-order
    (let ((seen '()))
      (loop for name across tool-order
            do (when (member name seen :test #'equal)
                 (error 'tool-order-duplicate-error :name name))
               (push name seen))
      (unless (member +tool-order-rest+ seen :test #'equal)
        (error 'tool-order-missing-rest-error :rest +tool-order-rest+))))
  tool-order)

(defun %order-tools (tools tool-order known-names)
  "TOOLS in the configured order, with unlisted ones lexicographically at the rest
entry.

Unknown configured names signal; known but restricted names may simply be absent.
The answer is a fresh adjustable vector, because a waterfall listener appends to
it."
  (when (find-if (lambda (tool) (equal (%tool-name tool) +tool-order-rest+)) tools)
    (error 'reserved-tool-name-error :name +tool-order-rest+))
  (let ((sorted (stable-sort (copy-seq tools) #'%tool-name<)))
    (if (null tool-order)
        (let ((result (%tool-vector)))
          (loop for tool across sorted do (%push tool result))
          result)
        (progn
          (let ((unknown (remove-if (lambda (name)
                                      (or (equal name +tool-order-rest+)
                                          (gethash name known-names)))
                                    (coerce tool-order 'list))))
            (when unknown
              (error 'tool-order-unregistered-tools-error
                     :unknown unknown :known (%known-tools known-names))))
          (let ((result (%tool-vector)))
            (loop for name across tool-order
                  do (if (equal name +tool-order-rest+)
                         (loop for tool across sorted
                               unless (find (%tool-name tool) tool-order :test #'equal)
                                 do (%push tool result))
                         (loop for tool across sorted
                               when (equal (%tool-name tool) name)
                                 do (%push tool result))))
            result)))))

;;; ---------------------------------------------------------------------------
;;; Growable arrays
;;; ---------------------------------------------------------------------------
;;; The assembly's sections, contexts, and tools are appended to by waterfall
;;; listeners, so each is an adjustable vector with a fill pointer.  The original
;;; pushes onto a plain array.

(defun %section-vector ()
  "An empty growable section list."
  (make-array 4 :adjustable t :fill-pointer 0))

(defun %context-vector ()
  "An empty growable context list."
  (make-array 4 :adjustable t :fill-pointer 0))

(defun %tool-vector ()
  "An empty growable tool list."
  (make-array 4 :adjustable t :fill-pointer 0))

(defun %push (value vector)
  "Append VALUE to the growable VECTOR and answer VECTOR."
  (vector-push-extend value vector)
  vector)

;;; ---------------------------------------------------------------------------
;;; One layer of registrations
;;; ---------------------------------------------------------------------------

;;; The layer struct itself is the legacy package's.  A registration is visible to
;;; both protocol spellings only if a native instance's layer store holds the same
;;; aggregate the legacy functions read; the constructor below builds that
;;; aggregate, with this package's duplicate diagnostics.

(defun %duplicate-message (kind name scope)
  "The diagnostic for a duplicate KIND named NAME in SCOPE's layer.

A global duplicate names the per-agent route instead, because that is the one a
caller in a deployment-wide plugin actually wants."
  (if (null scope)
      (format nil "prompt ~a ~s is already registered (for a per-agent ~a, register through that agent's `agent.ctx` instead)"
              kind name (if (equal kind "variable") "value" "override"))
      (format nil "prompt ~a ~s is already registered in this scope" kind name)))

(defun make-prompt-layer (scope)
  "One layer of prompt registrations, with duplicate diagnostics for SCOPE's
ownership."
  (%make-prompt-layer
   :scope scope
   :sections (make-named-entries (lambda (name) (%duplicate-message "section" name scope)))
   :contexts (make-named-entries (lambda (name) (%duplicate-message "context" name scope)))
   :runtime-context-suppressors (make-anonymous-entries)
   :tool-providers (make-anonymous-entries)
   :variables (make-named-entries (lambda (name) (%duplicate-message "variable" name scope)))))

;;; ---------------------------------------------------------------------------
;;; The registry
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list ;; The two switches declare no schema default.  A default is substituted
         ;; for a MISSING value, and false is spelled NIL here, so a stated false
         ;; would be substituted away by a default of T.  The constructor reads them
         ;; by key presence instead — `GETF' with a default is the original's `??' —
         ;; which tells a stated false from an omitted key, and an omitted key is
         ;; then dropped from the resolved config.
         :include-harness-identity (schemastery:schema-boolean)
         :include-runtime-context (schemastery:schema-boolean)
         :persona-prefix (schemastery:schema-default (schemastery:schema-string) "")
         :persona-suffix (schemastery:schema-default (schemastery:schema-string) "")
         ;; `TOOL-ORDER' is a union rather than a bare array because an omitted
         ;; order and an explicitly empty one are different configurations — only
         ;; the latter is missing the rest entry — and an array schema resolves an
         ;; omitted key to its own empty array, which is the one answer that cannot
         ;; tell them apart.  A union declares no default, so an omitted key stays
         ;; NIL and is dropped; a stated NIL reads the same way.
         :tool-order (schemastery:schema-union
                      (list (schemastery:schema-array (schemastery:schema-string))
                            (schemastery:schema-const nil)))))
  "The service's configuration schema, for the CONFIGURATION constructor argument.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the CONFIGURATION argument."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION, signalling the framework's validation condition.

Construction calls this before any layer exists, so an unusable deployment leaves
no half-mounted service behind."
  (multiple-value-bind (validated issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    validated))

(defun %finite-p (value)
  "Return T when VALUE is a finite real number, the original's `Number.isFinite'."
  (and (realp value)
       (or (not (floatp value))
           (not (or (sb-ext:float-infinity-p value) (sb-ext:float-nan-p value))))))

(define-service system-prompt
    (:documentation
     "Registry for the prompt inputs assembled before each model step, provided to
the surrounding tree as `system-prompt'.

Registrations land in the layer for the registering context's scope, or in the
global layer when it has none, and are released with that context's fiber.  A
nearer scope shadows a name; sections and variables shadow, while tool providers
and runtime-context suppressors accumulate.

CONTEXT is the registration context that owns the layer effects and the change
notification; EMIT is the host emitter capability (omitted, the notification is
emitted through CONTEXT, which is the source's behavior); CONFIGURATION is the
row's own configuration plist, resolved and validated at construction.  No body
resolves a service through `cordis:context-get'.

ACTIVATE registers the built-ins and keeps every disposer; DEACTIVATE runs them
in reverse.  The layer store is the shared one the legacy package's functions
read, so a legacy consumer and a native consumer meet the same registrations.")
  ((context :initarg :context
            :initarg :ctx
            :reader system-prompt-service-context)
   (emit :initarg :emit
         :initform nil
         :accessor system-prompt-service-emit)
   (configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor system-prompt-service-configuration)
   ;; The layer store and the configured tool order use the legacy accessor
   ;; symbols: the legacy protocol functions read these two slots directly, and
   ;; naming the slots this way is what makes those functions work on a native
   ;; instance.  The store's own struct is shared for the same reason.
   (layers :initform nil :accessor %layers)
   (tool-order :initform nil :accessor %tool-order)
   (disposers :initform '()
              :accessor system-prompt-service-disposers)))

(defmethod initialize-instance :after ((registry system-prompt)
                                       &key &allow-other-keys)
  "Resolve the deployment configuration, validate the tool order, and build layers.

The layer store is built here (as the source's constructor built it) so the
registry can answer an assembly as soon as it is activated.  The change
notification is emitted from the registry's own context unless the caller supplied
a host emitter capability."
  (let ((context (system-prompt-service-context registry)))
    (unless context
      (error "system-prompt requires :CONTEXT as a constructor argument"))
    (let* ((configuration (resolve-configuration
                           (system-prompt-service-configuration registry)))
           (emit (or (system-prompt-service-emit registry)
                     (lambda (name &rest arguments)
                       (apply #'context-emit context name arguments)))))
      (setf (system-prompt-service-configuration registry) configuration
            (system-prompt-service-emit registry) emit
            (%tool-order registry)
            (validate-tool-order (getf configuration :tool-order))
            (%layers registry)
            (make-scoped-layers
             #'make-prompt-layer
             (lambda ()
               ;; The change notification is unfiltered, because a global change
               ;; affects every scope; the registry's own context is the one with
               ;; no scope of its own to filter it through.
               (funcall emit 'system-prompt/change))))))
  nil)

(defmethod activate ((registry system-prompt))
  "Register the built-ins, keeping every disposer for DEACTIVATE.

The built-ins are effects on the service's own context, so they survive the
disposal of any plugin that registered sections of its own — and a deployment
cannot replace the persona slot without shadowing it by name."
  (let ((ctx (system-prompt-service-context registry))
        (config (system-prompt-service-configuration registry)))
    (setf (system-prompt-service-disposers registry) '())
    (let ((disposers '()))
      (labels ((keep (dispose)
                 (setf disposers (append disposers (list dispose))
                       (system-prompt-service-disposers registry) disposers)))
        (handler-case
            (progn
              ;; `GETF''s default is the original's `??': an omitted key takes the
              ;; default and a stated one — including a stated false — stands.
              (when (getf config :include-harness-identity t)
                (keep (system-prompt-section
                       registry ctx
                       (list :name "harness:identity"
                             :order (system-prompt-get-section-order
                                     registry :harness-identity)
                             :text "You are an AI agent powered by DeepSeek Harness."))))
              (keep (system-prompt-section
                     registry ctx
                     (list :name +persona-prefix-section+
                           :order (system-prompt-get-section-order
                                   registry :deployment-persona-prefix)
                           :text (or (getf config :persona-prefix) ""))))
              (keep (system-prompt-section
                     registry ctx
                     (list :name +persona-suffix-section+
                           :order (system-prompt-get-section-order
                                   registry :deployment-persona-suffix)
                           :text (or (getf config :persona-suffix) ""))))
              (unless (getf config :include-runtime-context t)
                (keep (system-prompt-suppress-runtime-context registry ctx)))
              registry)
          (error (condition)
            (deactivate registry)
            (error condition)))))))

(defmethod deactivate ((registry system-prompt))
  "Run every registration's disposer, in reverse registration order.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op and a released effect is already disposed."
  (dolist (dispose (reverse (system-prompt-service-disposers registry)))
    (funcall dispose))
  (setf (system-prompt-service-disposers registry) '())
  (values))

(defun system-prompt-get-section-order (registry name)
  "The centrally owned placement of a repository prompt section.

NAME is one of the section placement keywords; an unallocated name answers NIL,
which the registration then refuses as a non-finite order."
  (declare (ignore registry))
  (getf +section-orders+ name))

(defun system-prompt-get-context-order (registry name)
  "The centrally owned placement of a repository runtime context."
  (declare (ignore registry))
  (getf +context-orders+ name))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun %system-prompt-section (registry ctx section)
  "Register an ordered prompt SECTION in CTX's scope.

SECTION is a plist of `:NAME', `:ORDER', `:TEXT' (a string or a function of the
assemble context), and optionally `:INTERPOLATE' (a stated NIL preserves the text
literally) and `:COMPLETE'.  A scoped section shadows a global one with the same
name; a duplicate within one layer and a non-finite order signal.  Registration
and disposal emit `system-prompt/change'.

Answers the exact Cordis effect disposer, so an owner can nest it in an ordered
composite effect."
  (unless (%finite-p (getf section :order))
    (error 'prompt-entry-order-not-finite-error
           :role "section" :name (getf section :name)))
  (scoped-layers-effect
   (%layers registry) ctx
   (lambda (layer)
     (named-entries-insert (prompt-layer-sections layer) (getf section :name) section))
   :label "systemPrompt.section()"))

(defun %system-prompt-context (registry ctx context)
  "Register ordered dynamic CONTEXT in CTX's scope.

CONTEXT is a plist of `:NAME', `:ORDER', and `:TEXT' (a string or a function of
the assemble context).  Scoped entries shadow global ones with the same name."
  (unless (%finite-p (getf context :order))
    (error 'prompt-entry-order-not-finite-error
           :role "context" :name (getf context :name)))
  (scoped-layers-effect
   (%layers registry) ctx
   (lambda (layer)
     (named-entries-insert (prompt-layer-contexts layer) (getf context :name) context))
   :label "systemPrompt.context()"))

(defun %system-prompt-suppress-runtime-context (registry ctx)
  "Suppress every dynamic runtime-context contribution in CTX's scope, without
changing the services that own or enforce those facts.

Several suppressors may be registered in one layer and remain independently
disposable; any one of them suppresses the layer."
  (scoped-layers-effect
   (%layers registry) ctx
   (lambda (layer)
     (anonymous-entries-append (prompt-layer-runtime-context-suppressors layer) t))
   :label "systemPrompt.suppressRuntimeContext()"))

(defun %system-prompt-tools (registry ctx provider)
  "Register a tool-schema PROVIDER in CTX's scope.

PROVIDER is called for each assembly with the assemble context and answers a plist
of `:SCHEMAS' (a vector of tool schemas) and optionally `:KNOWN-NAMES' (the
pre-restriction name universe for order validation, defaulting to the schemas'
own names).  Global and matching scoped providers both contribute."
  (scoped-layers-effect
   (%layers registry) ctx
   (lambda (layer)
     (anonymous-entries-append (prompt-layer-tool-providers layer) provider))
   :label "systemPrompt.tools()"))

(defun %system-prompt-variable (registry ctx name provider)
  "Register the prompt variable NAME in CTX's scope.

PROVIDER is called for each assembly with the assemble context and answers the
value, or NIL for \"registered but no value here\" — rendering a section that
references it then fails.  Scoped values shadow globals; an invalid or duplicate
name signals."
  (unless (cl-ppcre:scan +variable-name-scanner+ name)
    (error 'invalid-prompt-variable-name-error :name name))
  (scoped-layers-effect
   (%layers registry) ctx
   (lambda (layer)
     (named-entries-insert (prompt-layer-variables layer) name provider))
   :label "systemPrompt.variable()"))

;;; ---------------------------------------------------------------------------
;;; Assembly
;;; ---------------------------------------------------------------------------

(defun %set-variable (variables name value)
  "VARIABLES with NAME bound to VALUE, keeping first-registration order.

`SETF GETF' would put a name it has not seen at the FRONT, so the diagnostic
listing the registered names would read in reverse registration order; the
original's `Object.keys' lists them in insertion order."
  (let ((key (%variable-key name)))
    (if (member key variables)
        (progn (setf (getf variables key) value) variables)
        (append variables (list key value)))))

(defun %run-variable-providers (entries context variables)
  "Run ENTRIES' providers into VARIABLES, answering the updated plist.

The original iterates a live `Map', so a provider that registers a further
variable while it runs is reached by the same loop; a snapshot reader is repeated
until no unvisited entry remains, which visits the same set in the same insertion
order."
  (let ((seen '()))
    (loop
      (let ((progress nil))
        (dolist (cell (named-entries-entries entries))
          (unless (member (car cell) seen :test #'equal)
            (push (car cell) seen)
            (setf variables (%set-variable variables (car cell)
                                           (funcall (cdr cell) context)))
            (setf progress t)))
        (unless progress (return)))))
  variables)

(defun %detach-tool (tool)
  "TOOL's schema with a detached parameters object.

Only the three declared fields are kept, as the original's destructuring keeps
them: a provider's extra fields are not part of a tool schema."
  (list :name (getf tool :name)
        :description (getf tool :description)
        ;; The snapshot's second value is presence: the original's `structuredClone'
        ;; throws on a value it cannot represent, and dropping that to NIL here would
        ;; hand the model `"parameters": false' instead of failing the assembly.
        :parameters (multiple-value-bind (parameters present)
                        (snapshot-json-value (getf tool :parameters))
                      (unless present
                        (error 'tool-parameters-not-lossless-error
                               :tool-name (getf tool :name)))
                      parameters)))

(defun %assemble-section (definition context)
  "One section's assembled record: its resolved text, and its interpolation flag
when the definition states one."
  (let ((text (getf definition :text)))
    (list* :name (getf definition :name)
           :text (if (functionp text) (funcall text context) text)
           (when (member :interpolate definition)
             (list :interpolate (getf definition :interpolate))))))

(defun %assemble-contexts (entries context)
  "The assembled runtime context, ordered by placement.

The sort is stable and by placement alone, as the original's is: two contexts that
share a placement keep the order they were merged in."
  (let ((result (%context-vector)))
    (dolist (entry (stable-sort (mapcar #'cdr entries) #'%context-before-p))
      (let ((text (getf entry :text)))
        (%push (list :name (getf entry :name)
                     :text (if (functionp text) (funcall text context) text))
               result)))
    result))

(defun %system-prompt-assemble (registry ctx &optional (context '()))
  "Assemble global and scoped providers, detach tool parameters, apply canonical
ordering, then run the `system-prompt/assemble' waterfall.

CTX is the reading context and the dispatch point of that waterfall, so a listener
registered in a scope hears only that scope's assemblies.  The original reads
`this.ctx', which Cordis' traceable proxy rebinds to the caller; there is no proxy
here, so the context is an explicit argument — the convention EIKONAL.HARNESS.LLM.LLM and
EIKONAL.HARNESS.CORE.SESSION already follow.

CONTEXT is the caller's per-assembly plist: `:SCOPE' names the scope whose
providers and listeners participate, `:SIGNAL' is carried to listeners untouched,
and any other key is the caller's own.  Scoped sections and variables shadow
globals.

Answers the assembly: `:SECTIONS' and `:CONTEXTS' as growable vectors of
`(:NAME … :TEXT …)' records, `:TOOLS' in canonical order, and `:VARIABLES' as a
keyword-keyed plist.  The waterfall's answer is authoritative except that an
effective complete section is restored afterwards as the sole prompt section, and
a suppressed runtime context stays empty however a listener edited it."
  (let* ((scope (getf context :scope))
         (layers (%layers registry))
         (global (scoped-layers-global layers))
         (scope-layers (scoped-layers-chain-layers layers scope))
         (suppressed
           (or (not (anonymous-entries-empty-p
                     (prompt-layer-runtime-context-suppressors global)))
               (some (lambda (layer)
                       (not (anonymous-entries-empty-p
                             (prompt-layer-runtime-context-suppressors layer))))
                     scope-layers))))
    ;; Scoped variables shadow globals, so the scope chain is layered
    ;; farthest-first and the nearest scope has the final word on a name.
    (let ((variables (%run-variable-providers (prompt-layer-variables global)
                                              context '())))
      (dolist (layer scope-layers)
        (setf variables
              (%run-variable-providers (prompt-layer-variables layer) context variables)))
      (let* ((section-entries (scoped-layers-merge layers scope #'prompt-layer-sections))
             (context-entries (scoped-layers-merge layers scope #'prompt-layer-contexts))
             (providers (append (anonymous-entries-values
                                 (prompt-layer-tool-providers global))
                                (loop for layer in scope-layers
                                      append (anonymous-entries-values
                                              (prompt-layer-tool-providers layer)))))
             (collected (%tool-vector))
             (known-names (make-hash-table :test #'equal)))
        ;; Tool providers are snapshotted before any of them runs, so a provider
        ;; that registers another one is not reached until the next assembly.
        (dolist (provider providers)
          (let* ((result (funcall provider context))
                 (schemas (map 'vector #'%detach-tool (getf result :schemas))))
            (loop for tool across schemas do (%push tool collected))
            (dolist (name (coerce (or (getf result :known-names)
                                      (map 'list #'%tool-name schemas))
                                  'list))
              (setf (gethash name known-names) t))))
        (let* ((definitions (sort (mapcar #'cdr section-entries) #'%section-before-p))
               (completes (remove-if-not (lambda (section)
                                           (eq (getf section :complete) t))
                                         definitions)))
          (when (> (length completes) 1)
            (error 'multiple-complete-sections-error
                   :names (mapcar (lambda (section) (getf section :name)) completes)))
          (let ((assembled (%section-vector))
                (complete-section nil))
            (dolist (definition definitions)
              (let ((section (%assemble-section definition context)))
                (when (eq (getf definition :complete) t)
                  (setf complete-section (copy-list section)))
                (%push section assembled)))
            (let* ((contexts (if suppressed
                                 (%context-vector)
                                 (%assemble-contexts context-entries context)))
                   (tools (%order-tools collected (%tool-order registry) known-names))
                   ;; The waterfall sees the presentation only: sections, contexts,
                   ;; and variables.  Tool declarations come from the providers the
                   ;; executors register, so a listener cannot add or remove one —
                   ;; availability belongs to a registration's `when', not to an
                   ;; assembly hook.  This is the 0.2.1-rc.2 `PromptPresentation'
                   ;; split, and it is why a listener that used to read `:tools'
                   ;; here now reads NIL.
                   (assembly (list :sections assembled
                                   :contexts contexts
                                   :variables variables))
                   (transformed
                     (cordis:context-waterfall
                      (eikonal.harness.core.scope:scope-target ctx registry scope)
                      'system-prompt/assemble assembly context
                      (lambda (current inner-context next)
                        (declare (ignore inner-context next))
                        current))))
              (let ((result (if (and (null complete-section) (not suppressed))
                                transformed
                                (list :sections (if complete-section
                                                    (vector complete-section)
                                                    (getf transformed :sections))
                                      :contexts (if suppressed (vector) (getf transformed :contexts))
                                      :variables (getf transformed :variables)))))
                ;; A `:tools' member a listener returned is dropped rather than
                ;; honoured, which is what makes the provider list authoritative.
                (append (loop for (key value) on result by #'cddr
                              unless (eq key :tools)
                                append (list key value))
                        (list :tools tools))))))))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; Two directions, because the tree row is not swapped yet.
;;;
;;; Native consumer, legacy provider
;;;   The standard driver still mounts the legacy SYSTEM-PROMPT plugin, and every
;;;   consumer that has switched its imports resolves that instance under
;;;   +SYSTEM-PROMPT-SERVICE-NAME+.  The protocol entry points below therefore
;;;   dispatch a legacy instance onto the legacy function of the same role, so the
;;;   object the tree provides answers a native consumer unchanged.
;;;
;;; Legacy consumer, native provider
;;;   The legacy protocol functions read two slot accessors and the layer store's
;;;   struct accessors.  The native class names its slots with those same accessor
;;;   symbols and builds the shared layer aggregate, so every legacy operation
;;;   works on the object the adapter provides under +SYSTEM-PROMPT-SERVICE-NAME+;
;;;   the two framework accessors below are the rest of that return half.
;;;
;;; The bridge goes away with the legacy package.

(defun %legacy-registry-p (registry)
  "Whether REGISTRY is the legacy provider the tree still mounts."
  (typep registry 'eikonal.harness.core.system-prompt:system-prompt))

(defun system-prompt-section (registry ctx section)
  "Register an ordered prompt SECTION in CTX's scope.

SECTION is a plist of `:NAME', `:ORDER', `:TEXT' (a string or a function of the
assemble context), and optionally `:INTERPOLATE' (a stated NIL preserves the text
literally) and `:COMPLETE'.  A scoped section shadows a global one with the same
name; a duplicate within one layer and a non-finite order signal.  Registration
and disposal emit `system-prompt/change'.

Answers the exact Cordis effect disposer, so an owner can nest it in an ordered
composite effect."
  (if (%legacy-registry-p registry)
      (eikonal.harness.core.system-prompt:system-prompt-section registry ctx section)
      (%system-prompt-section registry ctx section)))

(defun system-prompt-context (registry ctx context)
  "Register ordered dynamic CONTEXT in CTX's scope.

CONTEXT is a plist of `:NAME', `:ORDER', and `:TEXT' (a string or a function of
the assemble context).  Scoped entries shadow global ones with the same name."
  (if (%legacy-registry-p registry)
      (eikonal.harness.core.system-prompt:system-prompt-context registry ctx context)
      (%system-prompt-context registry ctx context)))

(defun system-prompt-suppress-runtime-context (registry ctx)
  "Suppress every dynamic runtime-context contribution in CTX's scope, without
changing the services that own or enforce those facts.

Several suppressors may be registered in one layer and remain independently
disposable; any one of them suppresses the layer."
  (if (%legacy-registry-p registry)
      (eikonal.harness.core.system-prompt:system-prompt-suppress-runtime-context registry ctx)
      (%system-prompt-suppress-runtime-context registry ctx)))

(defun system-prompt-tools (registry ctx provider)
  "Register a tool-schema PROVIDER in CTX's scope.

PROVIDER is called for each assembly with the assemble context and answers a plist
of `:SCHEMAS' (a vector of tool schemas) and optionally `:KNOWN-NAMES' (the
pre-restriction name universe for order validation, defaulting to the schemas'
own names).  Global and matching scoped providers both contribute."
  (if (%legacy-registry-p registry)
      (eikonal.harness.core.system-prompt:system-prompt-tools registry ctx provider)
      (%system-prompt-tools registry ctx provider)))

(defun system-prompt-variable (registry ctx name provider)
  "Register the prompt variable NAME in CTX's scope.

PROVIDER is called for each assembly with the assemble context and answers the
value, or NIL for \"registered but no value here\" — rendering a section that
references it then fails.  Scoped values shadow globals; an invalid or duplicate
name signals."
  (if (%legacy-registry-p registry)
      (eikonal.harness.core.system-prompt:system-prompt-variable registry ctx name provider)
      (%system-prompt-variable registry ctx name provider)))

(defun system-prompt-assemble (registry ctx &optional (context '()))
  "Assemble global and scoped providers, detach tool parameters, apply canonical
ordering, then run the `system-prompt/assemble' waterfall.

CTX is the reading context and the dispatch point of that waterfall, so a listener
registered in a scope hears only that scope's assemblies.  The original reads
`this.ctx', which Cordis' traceable proxy rebinds to the caller; there is no proxy
here, so the context is an explicit argument — the convention EIKONAL.HARNESS.LLM.LLM and
EIKONAL.HARNESS.CORE.SESSION already follow.

CONTEXT is the caller's per-assembly plist: `:SCOPE' names the scope whose
providers and listeners participate, `:SIGNAL' is carried to listeners untouched,
and any other key is the caller's own.  Scoped sections and variables shadow
globals.

Answers the assembly: `:SECTIONS' and `:CONTEXTS' as growable vectors of
`(:NAME … :TEXT …)' records, `:TOOLS' in canonical order, and `:VARIABLES' as a
keyword-keyed plist.  The waterfall's answer is authoritative except that an
effective complete section is restored afterwards as the sole prompt section, and
a suppressed runtime context stays empty however a listener edited it."
  (if (%legacy-registry-p registry)
      (eikonal.harness.core.system-prompt:system-prompt-assemble registry ctx context)
      (%system-prompt-assemble registry ctx context)))

(defmethod service-ctx ((registry system-prompt))
  "The registration context, so the legacy protocol keeps its effect on the tree.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (system-prompt-service-context registry))

(defmethod service-config ((registry system-prompt))
  "The resolved configuration, so a legacy read answers what the source answered."
  (system-prompt-service-configuration registry))
