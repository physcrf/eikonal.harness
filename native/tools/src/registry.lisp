;;;; registry.lisp --- the tool registry service and its views
;;;;
;;;; Extracted from INDEX.LISP: INDEX keeps the vocabulary, the tool-definition
;;;; reader, the JSON projections, and the configuration; this file owns the
;;;; TOOL-RUNTIME service, the per-scope views, registration, and the schema
;;;; projections.
;;;;
;;;; Loaded after INDEX and before EXECUTION-PIPELINE: the pipeline drives these
;;;; views, and this file's view constructor calls SHAPE-DISPATCH-LOG, which the
;;;; pipeline defines — that one name is declared forward in INDEX.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; The registry
;;; ---------------------------------------------------------------------------

(define-service tool-runtime-service
    (:documentation
     "Tool registry and execution pipeline, provided as the `tools' service.

Scoped registrations shadow globals; one visibility resolver feeds presentation,
lookup, and dispatch.

CONTEXT is the registration context the registry owns its prompt-provider
registration through and emits `tools/change' on.  SYSTEM-PROMPT is the prompt
registry the tool-schema provider is registered with; it is a constructor
argument because every deployment mounts one and this class must not reach a
service through the surrounding tree.

The capability seams are constructor arguments as well, and all of them are
optional: PTC-RUNTIME is the backend a non-native presentation runs programs on,
APPROVAL is the channel an `ask' decision routes through, SANDBOX-POLICY resolves
standing file authority before a program runs, and WORKING-DIRECTORY supplies
the committed directory a program starts in.  A deployment that mounts none of
them keeps the documented degrade: a missing approval channel denies, a missing
PTC runtime is refused at first use, and `run_code' falls back to the Session
header's original directory.  WARN is the host warning sink, taken as a function,
so this class names no Cordis logger.  CONFIGURATION is the row's own
configuration plist.  ACTIVATE registers the prompt provider and keeps its
disposer; DEACTIVATE runs every disposer in reverse.")
  ((deferred-contexts :initform nil :accessor %deferred-contexts)
   (concluding-executions :initform nil :accessor %concluding-executions)
   (cancellation-states :initform nil :accessor %cancellation-states)
   (content-finalizers :initform nil :accessor %content-finalizers)
   (content-projectors :initform nil :accessor %content-projectors)
   (canonical-results :initform nil :accessor %canonical-results)
   (layers :initform nil :accessor %layers)
   (executor :initform nil :accessor %executor)
   (executor-explicit :initform nil :accessor %executor-explicit)
   (default-mode :initform :native :accessor %default-mode)
   (max-parallel-sub-calls :initform 10 :accessor %max-parallel-sub-calls)
   ;; Per-deployment retry budget; see RECOVERY.LISP.  A global special keeps
   ;; the restart's default reachable from a caller outside the registry, but
   ;; the registry's value is what the retry restart consults.
   (max-retry-attempts :initform 1 :accessor %max-retry-attempts)
   ;; The automatic recovery policy: called with the original condition and
   ;; the execution before TOOL-CALL-FAILED is signalled.  The default retries
   ;; only a tool that declared the failure retryable; NIL disables automation
   ;; and leaves the restarts to an explicit handler.
   (recovery-policy :initform #'retry-declared-tool-failure :accessor %recovery-policy)
   (transport :initform nil :accessor %transport)
   ;; Constructor-injected dependencies and capabilities.
   (context :initarg :context :reader tool-runtime-service-context)
   (system-prompt :initarg :system-prompt :reader tool-runtime-service-system-prompt)
   (configuration :initarg :configuration :initform nil
                  :reader tool-runtime-service-configuration)
   (ptc-runtime :initarg :ptc-runtime :initform nil
                :reader tool-runtime-service-ptc-runtime)
   (approval :initarg :approval :initform nil
             :reader tool-runtime-service-approval)
   (sandbox-policy :initarg :sandbox-policy :initform nil
                   :reader tool-runtime-service-sandbox-policy)
   (working-directory :initarg :working-directory :initform nil
                      :reader tool-runtime-service-working-directory)
   (warn :initarg :warn :initform nil :reader tool-runtime-service-warn)
   (disposers :initform '() :accessor tool-runtime-service-disposers)))

(defun %warn (registry control &rest arguments)
  "Report CONTROL through REGISTRY's injected warning sink, if it has one."
  (let ((warn (tool-runtime-service-warn registry)))
    (when warn
      (apply warn control arguments))))

(defun tool-runtime-max-retry-attempts (registry)
  "REGISTRY's retry budget: how many times RETRY-TOOL-CALL may rerun a body."
  (%max-retry-attempts registry))

(defun tool-runtime-recovery-policy (registry)
  "REGISTRY's automatic recovery policy, or NIL when it has none.

The policy is called with a body failure's original condition and the execution
before TOOL-CALL-FAILED is signalled.  It may invoke any of the recovery restarts;
returning NIL lets the signal reach ordinary handlers and then the canonical error
result.  See RECOVERY.LISP."
  (%recovery-policy registry))

(defun (setf tool-runtime-recovery-policy) (policy registry)
  "Replace REGISTRY's automatic recovery policy.

NIL disables automation without disabling the restarts: a handler bound around
TOOL-RUNTIME-EXECUTE can still invoke them.  The default policy retries only a
tool that declared the failure retryable."
  (setf (%recovery-policy registry) policy))

(defmethod print-object ((registry tool-runtime-service) stream)
  "Print REGISTRY as its presentation mode and whether automation is on."
  (print-unreadable-object (registry stream :type t :identity t)
    (format stream "mode=~(~a~) recovery=~(~a~)"
            (%default-mode registry)
            (if (%recovery-policy registry) :on :off))))

(defmethod describe-object ((registry tool-runtime-service) stream)
  "Describe REGISTRY's mode, recovery policy, and global tool names for the REPL."
  (format stream "~&~a~%  mode: ~(~a~)~%  recovery: ~a~%  max parallel sub-calls: ~d~%"
          registry
          (%default-mode registry)
          (if (%recovery-policy registry) "on" "off")
          (%max-parallel-sub-calls registry))
  (when (%layers registry)
    (let ((names (loop for cell in (named-entries-entries
                                    (%tool-layer-tools
                                     (scoped-layers-global (%layers registry))))
                       collect (car cell))))
      (format stream "  global tools (~d): ~{~a~^, ~}~%" (length names) names))))

(defmethod initialize-instance :after ((registry tool-runtime-service)
                                       &key &allow-other-keys)
  "Build the layer store and every identity table, and validate the configuration.

Every identity table is weak: an execution or a result nobody else holds must not
be kept alive by the registry's own bookkeeping, which is what the original's
WeakMap and WeakSet buy.

Every identity table is also synchronized: the dispatch stage runs on a worker
thread, and it records the canonical results and the concluding executions a
call produced, so the caller's thread and the worker reach the same table at
once.

The configuration is validated here, at construction, so a deployment that still
writes the removed `mode' or `max-parallel-sub-calls' field is refused before the
service starts rather than loading with a silently ignored answer."
  (let* ((ctx (tool-runtime-service-context registry))
         (config (validate-config (or (tool-runtime-service-configuration registry)
                                      '()))))
    (setf (%deferred-contexts registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%concluding-executions registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%cancellation-states registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%content-finalizers registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%content-projectors registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%canonical-results registry)
          (make-hash-table :test 'eq :weakness :key :synchronized t)
          (%default-mode registry) :native
          (%max-parallel-sub-calls registry) 10
          (%max-retry-attempts registry)
          (or (getf config :max-tool-retry-attempts) 1)
          (%layers registry)
          (make-scoped-layers #'make-tool-layer
                              ;; The change notification is deliberately
                              ;; unfiltered: a global change concerns every
                              ;; agent's next assembly, so a scoped listener
                              ;; subscribing here sees every change.
                              (lambda () (host:context-emit ctx 'tools/change))))
    nil))

(defmethod activate ((registry tool-runtime-service))
  "Register the tool-schema provider with the prompt registry.

The provider is the only registration this service owns; selecting an executor is
the executor row's activation, and the PTC sections are registered there.  Every
disposer is kept so DEACTIVATE can withdraw exactly what this activation added."
  (let ((prompts (tool-runtime-service-system-prompt registry)))
    (setf (tool-runtime-service-disposers registry)
          (list (system-prompt-tools
                 prompts (tool-runtime-service-context registry)
                 (lambda (context)
                   (wire-schemas registry
                                 (getf context :scope)
                                 (getf context :tool-set)))))))
  registry)

(defmethod deactivate ((registry tool-runtime-service))
  "Run every disposer this registry owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, so this is a
no-op for a service that never registered its provider."
  (dolist (dispose (reverse (tool-runtime-service-disposers registry)))
    (funcall dispose))
  (setf (tool-runtime-service-disposers registry) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; Presentation
;;; ---------------------------------------------------------------------------

(defparameter +ptc-only-instruction+
  (concatenate 'string
               "`" +run-code-name+ "` is the only tool you can call directly"
               " — a tool call naming any other tool fails. Reach every tool the"
               " SDK declares below from inside the program.")
  "The model-facing statement of the `ptc' collapse.

Names the consequence (the call fails) and the route (inside the program),
because a rule the model can only discover by being denied is one it corrects too
late.")

(defparameter +sdk-renderers+
  (list (cons "typescript" #'render-tools-sdk)
        (cons "python" #'render-tools-sdk-py))
  "Language → SDK-section renderer, checked against +PTC-SDK-LANGUAGES+.

The registry looks the loaded runtime's language up in this table when it
assembles the `tools:sdk' section under a non-native mode; a runtime whose
language has no entry fails the assembly loudly.  A table rather than a `case'
because both `run_code' schema flavors and this table index the same vocabulary,
so adding a backend language is one entry here and one there.  A hash table would
have no prototype to defend against, so the original's `Object.hasOwn' guard has
no counterpart to make.")

(defun %sdk-renderer (language)
  "The SDK-section renderer for LANGUAGE, or NIL when none is registered."
  (cdr (assoc language +sdk-renderers+ :test #'equal)))

(defun collapse-section (registry)
  "The prompt statement of the `ptc' executor collapse, as a section registration.

Registered wherever the SDK section is, and rendering empty outside an effective
`ptc'.  Every tool contributes its own guidance section naming its tool, none of
them qualify how that tool is reached, and they all render before the SDK; without
this the model reads a catalog of tools it is told to use and no statement that
only `run_code' may be called, so it emits a native call, receives `UNKNOWN_TOOL'
for a tool the prompt just declared, and concludes the deployment is
inconsistent.  `both' renders empty: native calls do execute there, so the rule
would be false."
  (let ((prompts (tool-runtime-service-system-prompt registry)))
    (list :name "tools:ptc-only"
          :order (system-prompt-get-section-order prompts :ptc-only)
          ;; The SAME predicate the executor denies by, so the prompt cannot
          ;; state a rule the registry does not enforce.
          :text (lambda (context)
                  (if (eq (mode-for registry (getf context :scope)) :ptc)
                      +ptc-only-instruction+
                      "")))))

(defun sdk-section (registry)
  "The generated-SDK prompt section, as a section registration.

Registered globally by a PTC-mode deployment and per scope by PRESENT-AS.  The
body regenerates from the CALLING scope and renders empty for an agent presenting
natively — an agent that opted out under a PTC-mode deployment still sees the
global registration, and an empty section is dropped from the rendered prompt."
  (let ((prompts (tool-runtime-service-system-prompt registry)))
    (list :name "tools:sdk"
          :order (system-prompt-get-section-order prompts :tools-sdk)
          :interpolate nil
          :text (lambda (context)
                  (let ((scope (getf context :scope)))
                    (if (eq (mode-for registry scope) :native)
                        ""
                        (let* ((runtime (require-ptc-runtime registry (mode-for registry scope)))
                               (render (%sdk-renderer (ptc-runtime-language runtime))))
                          (unless render
                            (error 'sdk-renderer-missing-error
                                   :language (ptc-runtime-language runtime)))
                          (funcall render (sdk-schemas registry scope (getf context :tool-set))
                                   :program-format (ptc-runtime-program-format runtime)))))))))

(defun mode-for (registry &optional scope)
  "The presentation one scope's agent sees: its own declaration, else the default.

Nearest scope wins along the chain, so a preset's standing declaration covers
every agent parented under it.  The mode decides what the model SEES, which is
exactly the class of fact the chain inherits."
  (dolist (layer (reverse (scoped-layers-chain-layers (%layers registry) scope))
                 (%default-mode registry))
    (let ((mode (%tool-layer-mode layer)))
      (when mode (return mode)))))

(defun require-ptc-runtime (registry mode)
  "Resolve the PTC runtime or signal the actionable misconfiguration error.

Read at use time — assembly or `run_code' execution — rather than through the
service's inject list: an inject entry would hold `tools' and every tool plugin
behind it hostage to a PTC runtime existing even under `mode: 'native''.  The
runtime language is checked against the renderer table here, so a language with no
renderer is refused at the same one place either way."
  (let ((runtime (tool-runtime-service-ptc-runtime registry)))
    (unless runtime
      (error 'ptc-runtime-missing-error :mode (%mode-name mode)))
    (unless (%sdk-renderer (ptc-runtime-language runtime))
      (error 'unsupported-runtime-language-error
             :table "SDK renderer"
             :language (ptc-runtime-language runtime)
             :known (format nil "~{~s~^, ~}" (mapcar #'car +sdk-renderers+))))
    runtime))

(defun tool-runtime-transport-schema (registry)
  "The `run_code' transport's model-facing schema, built on first need.

Exported for the PTC executor, which owns the decision to present the transport but
not the transport itself: the factory lives here, beside the registry it closes
over, and the executor asks for what it must declare."
  (schema-of (require-ptc-transport registry) nil))

(defun require-ptc-transport (registry)
  "The reserved `run_code' transport, built on first need.

It never enters the global layer: a per-agent restriction must not remove it, and
a scoped registration must not shadow it.  The visibility resolver appends it
after resolving the filterable layers, and only for a scope whose mode presents
it.  Built lazily because which agents run a code mode is not known when the
service is constructed, and the transport is stateless beyond its closures."
  (or (%transport registry)
      (setf (%transport registry)
            (create-run-code-tool
             registry
             (list
              :require-runtime (lambda () (require-ptc-runtime registry (%default-mode registry)))
              ;; Read at use time: an unmount mid-session degrades the ask to
              ;; a denial on the next call, as it does upstream.
              ;; The approval SERVICE is not an ESCALATION-APPROVER: the sandbox
              ;; seam declares that protocol as an abstract condition class a
              ;; tool layer satisfies by subclassing, so the raw service would
              ;; answer NO-APPLICABLE-METHOD for every escalation.  Wrap it, as
              ;; the filesystem and bash tools do.
              :peek-approver (lambda ()
                               (%escalation-approver
                                (tool-runtime-service-approval registry)))
              :peek-runtime (lambda ()
                              (tool-runtime-service-ptc-runtime registry))
              :resolve-sandbox-policy
              (lambda (exec)
                (let ((policy (tool-runtime-service-sandbox-policy registry)))
                  (unless policy
                    (error 'sandbox-policy-missing-error))
                  (let ((agent (execution-agent (execution-from-plist exec))))
                    (sandbox-policy-resolve
                     policy
                     (if agent (list :session (agent-session agent)) '())))))
              :max-parallel (%max-parallel-sub-calls registry)
              :shape-dispatch-log (lambda (dispatch) (shape-dispatch-log registry dispatch)))))))

(defun tool-runtime-present-as (registry ctx mode)
  "Present CTX's scope tools in MODE instead of the deployment default.

Scoped only, and one declaration per scope: a process-global override would be
the `mode' config field instead.  Answers the exact disposer that restores the
deployment default.

CTX is the registering context — the port's answer for the original's traceable
`this.ctx`, which Cordis rebinds to the caller; see EIKONAL.HARNESS.CORE.SYSTEM-PROMPT for the
convention.  It is what decides both which scope hears the new presentation and
which fiber owns the registration."
  (when (null (scope-of ctx))
    (error 'present-as-unscoped-error))
  (let ((prompts (tool-runtime-service-system-prompt registry))
        (restore (scoped-layers-effect
                  (%layers registry) ctx
                  (lambda (layer)
                    (let ((existing (%tool-layer-mode layer)))
                      (when existing
                        (error 'present-as-conflict-error
                               :mode (%mode-name mode) :existing (%mode-name existing)))
                      (setf (%tool-layer-mode layer) mode)
                      (lambda () (setf (%tool-layer-mode layer) nil))))
                  :label "tools.presentAs()"))
        (sections '()))
    (handler-case
        (unless (eq mode :native)
          ;; The SDK and collapse sections are per scope for the same reason the
          ;; mode is.  Under a deployment that already defaults to PTC mode this
          ;; shadows the global registration with an identical body, which costs
          ;; nothing and keeps one rule instead of a case analysis.
          (setf sections (list (system-prompt-section prompts ctx (collapse-section registry))
                               (system-prompt-section prompts ctx (sdk-section registry)))))
      (error (condition)
        (dolist (dispose sections) (funcall dispose))
        (funcall restore)
        (error condition)))
    (lambda ()
      (dolist (dispose (reverse sections)) (funcall dispose))
      (funcall restore)
      nil)))

;;; ---------------------------------------------------------------------------
;;; One scope's view
;;; ---------------------------------------------------------------------------

(defstruct (tool-view (:constructor %make-tool-view
                                    (&key visible known-names conditions
                                          restrictable-names)))
  "One scope's resolved registry facts, as an object rather than a plist.

VISIBLE is the admitted name-to-definition alist; KNOWN-NAMES is the surface before
restriction; CONDITIONS is the name-to-predicate alist; RESTRICTABLE-NAMES is the
hash table of names a restriction may hide.  The struct is internal: TOOL-RUNTIME-GET
and the other public entry points still answer definitions and names."
  (visible nil :read-only t)
  (known-names nil :read-only t)
  (conditions nil :read-only t)
  (restrictable-names nil :read-only t))

(defun %visible-entries (registry scope)
  "The visible name-to-definition alist for SCOPE, and the facts VIEW reuses.

A restriction filters what a scope inherits — the global layer and every ancestor
layer on its chain — and never what its OWN layer registers.  That exemption is
what a per-child capability filter has to keep intact: the delegation runtime
registers a child's structured-output tool into the child's own layer, and a
filter naming the capabilities the child may use must not strip the machinery it
answers through.

Answers `(VALUES visible inherited chain own)'.  INHERITED is the merged
pre-restriction surface, CHAIN the scope's existing overlays farthest first, and
OWN the scope's own layer or NIL.  A lookup needs only VISIBLE; VIEW needs the
other three to state the pre-restriction facts, and computing them in one place
keeps the two readers from drifting apart."
  (let* ((layers (%layers registry))
         (chain (scoped-layers-chain-layers layers scope))
         (own (scoped-layers-peek layers scope))
         ;; Inherited surface, nearest ancestor last: a nearer scope's same-name
         ;; entry shadows a farther one's, and the global layer is the farthest.
         (inherited (named-entries-entries (%tool-layer-tools (scoped-layers-global layers)))))
    (dolist (layer chain)
      (unless (eq layer own)
        (dolist (cell (named-entries-entries (%tool-layer-tools layer)))
          (setf inherited (%alist-set inherited (car cell) (cdr cell))))))
    (let ((visible '()))
      (dolist (cell inherited)
        ;; Restrictions intersect across the whole chain: any scope on it may
        ;; mask an inherited name for everything nested inside it.
        (when (every (lambda (layer) (%layer-admits-p layer (car cell))) chain)
          (push cell visible)))
      (setf visible (nreverse visible))
      ;; The scope's own registrations last, shadowing an inherited name and
      ;; outside the filter above.
      (when own
        (dolist (cell (named-entries-entries (%tool-layer-tools own)))
          (setf visible (%alist-set visible (car cell) (cdr cell)))))
      ;; Presentation infrastructure is resolved last and outside capability
      ;; filtering.  Per scope: a native agent must not find `run_code' in its
      ;; dispatch table because some other agent presents it.
      (unless (eq (mode-for registry scope) :native)
        (setf visible (%alist-set visible +run-code-name+ (require-ptc-transport registry))))
      (values visible inherited chain own))))

(defun view (registry &optional scope)
  "Resolve every registry fact one scope needs in one layer traversal.

The visible alist applies restrictions to the INHERITED surface, then the scope's
own registrations and the reserved transport; the other two answers retain the
pre-restriction facts the restriction and prompt-order checks need.

The visible half is %VISIBLE-ENTRIES, shared with TOOL-RUNTIME-GET, so a lookup
computes only what it reads.  A restriction filters what a scope inherits — the
global layer and every ancestor layer on its chain — and never what its OWN layer
registers.  That exemption is what a per-child capability filter has to keep
intact: the delegation runtime registers a child's structured-output tool into the
child's own layer, and a filter naming the capabilities the child may use must not
strip the machinery it answers through."
  (multiple-value-bind (visible inherited chain own)
      (%visible-entries registry scope)
    (let* ((layers (%layers registry))
           (known '())
           (conditions (loop for name being the hash-keys
                               of (%tool-layer-conditions (scoped-layers-global layers))
                               using (hash-value when)
                             collect (cons name when)))
           (restrictable (make-hash-table :test #'equal)))
      ;; Merged with the same shadowing rule as the definitions: a nearer layer's
      ;; registration decides whether the name is conditional, so re-registering a
      ;; name without `when' clears an inherited gate instead of inheriting it.
      (dolist (layer chain)
        (unless (eq layer own)
          (dolist (cell (named-entries-entries (%tool-layer-tools layer)))
            (setf conditions (%alist-set conditions (car cell)
                                         (gethash (car cell) (%tool-layer-conditions layer)))))))
      (dolist (cell inherited)
        (push (car cell) known)
        (setf (gethash (car cell) restrictable) t))
      (when own
        (dolist (cell (named-entries-entries (%tool-layer-tools own)))
          (push (car cell) known)
          (setf conditions (%alist-set conditions (car cell)
                                       (gethash (car cell) (%tool-layer-conditions own))))))
      (%make-tool-view :visible visible
                       :known-names (nreverse known)
                       :conditions conditions
                       :restrictable-names restrictable))))

;;; ---------------------------------------------------------------------------
;;; Lookup entry points (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; A definition is the wire plist the registry stores, so every lookup answers a
;;; list (NIL for "not visible").  The name is the model-facing string; a caller
;;; that resolves an EXECUTION supplies the name its own accessor answered.

(declaim
 (ftype (function (tool-runtime-service string &optional t) list)
        tool-runtime-get)
 (ftype (function (tool-runtime-service string &optional t t) list)
        tool-runtime-executable)
 (ftype (function (tool-runtime-service string t t &optional t) list)
        resolve-execution))

(defun tool-runtime-get (registry name &optional scope)
  "The definition NAME resolves to for SCOPE, or NIL when none is visible.

Presenters pass the calling agent so the rendered card matches the definition
that actually executed; an omitted scope is the global view."
  (check-type registry tool-runtime-service)
  (check-type name string)
  ;; A lookup reads only the visible alist, so it skips the known/conditions/
  ;; restrictable facts VIEW builds for restriction and prompt-order checks.
  (cdr (assoc name (nth-value 0 (%visible-entries registry scope)) :test #'equal)))

;;; ---------------------------------------------------------------------------
;;; Step admission
;;; ---------------------------------------------------------------------------

(defstruct (resolved-tool-set (:constructor %make-resolved-tool-set))
  "One step's admitted registrations, shared by declarations and dispatch.

DEFINITIONS is the frozen name-to-definition alist RESOLVE produced; CLOSED-P is
set by DISPOSE once the step's batch has settled, after which VIEW answers nothing.
REGISTRY is retained so VIEW can re-check that each admitted name is still the
registration it admitted: a hot reload, an MCP reconnect, or a skill reload that
re-registers a tool mid-step must fail that step's unstarted calls instead of
running a body the step never approved.

The port freezes the surface at RESOLVE time rather than re-deriving it per call,
because there is no event loop interleaving registrations with a batch; the
identity re-check in VIEW is what preserves the original's rule that a removed
registration cannot be restored by a late condition result."
  (registry nil)
  (scope nil)
  (definitions nil)
  (closed-p nil))

(defun tool-runtime-resolve (registry context)
  "Resolve every conditional registration once for the step described by CONTEXT.

CONTEXT states `:agent', `:model-selection', and `:signal'; that plist is what each
registration's `when' receives.  Answers a RESOLVED-TOOL-SET holding the admitted
names, or signals TOOL-ACTIVATION-ERROR when a condition fails — a failure ends the
turn rather than silently dropping the tool.

The port's cancellation is a polled signal rather than a thrown one, so this
evaluates every condition; a step that observes an abort afterwards discards the set
without dispatching.  Conditions are expected to be cheap synchronous predicates."
  (let* ((agent (getf context :agent))
         (resolved (view registry agent))
         (cells (tool-view-visible resolved))
         (conditions (tool-view-conditions resolved))
         (admitted '()))
    (dolist (cell cells)
      (let* ((name (car cell))
             (when (cdr (assoc name conditions :test #'equal))))
        (when (or (null when)
                  (handler-case (funcall when context)
                    (error (cause)
                      (error 'tool-activation-error :name name :cause cause))))
          (push cell admitted))))
    (%make-resolved-tool-set :registry registry
                             :scope agent
                             :definitions (nreverse admitted))))

(defun resolved-tool-set-view (set scope)
  "The registrations SET admits for SCOPE, after re-checking they still exist.

Answers an alist, empty when SET is closed or when SCOPE is not the agent it was
resolved for — admission is per-step and per-agent, never inherited."
  (if (or (resolved-tool-set-closed-p set)
          (not (eq scope (resolved-tool-set-scope set))))
      '()
      (let ((current (tool-view-visible
                      (view (resolved-tool-set-registry set) scope))))
        (loop for cell in (resolved-tool-set-definitions set)
              when (eq (cdr cell) (cdr (assoc (car cell) current :test #'equal)))
                collect cell))))

(defun resolved-tool-set-dispose (set)
  "Close SET after its step's batch settles; later VIEW answers nothing."
  (setf (resolved-tool-set-closed-p set) t)
  nil)

(defun tool-runtime-executable (registry name &optional scope tool-set)
  "The definition a call may execute, or NIL when it must fail as an unknown tool.

With a step's admitted SET, the set decides.  Without one, only an unconditional
registration is executable: a conditional tool called outside a model step has no
admission to run under, which is the original's `UNKNOWN_TOOL' answer."
  (check-type registry tool-runtime-service)
  (check-type name string)
  (if (and tool-set (not (resolved-tool-set-closed-p tool-set)))
      (cdr (assoc name (resolved-tool-set-view tool-set scope) :test #'equal))
      ;; One view answers both the condition test and the visible entry; the
      ;; second VIEW this used to build per call repeated the whole traversal.
      (let* ((resolved (view registry scope))
             (conditions (tool-view-conditions resolved)))
        (unless (cdr (assoc name conditions :test #'equal))
          (cdr (assoc name (tool-view-visible resolved) :test #'equal))))))

(defun %collapses-p (registry name scope nested)
  "Whether the `ptc' collapse denies a MODEL-DIRECT call naming NAME.

Only the reserved transport may be named; a nested sub-dispatch bypasses the
collapse.  One home for the security-relevant predicate, shared by
RESOLVE-EXECUTION and CREATE-EXECUTION so the two cannot drift apart.  Resolved
through MODE-FOR, never the deployment default: an agent given `ptc' by a preset
under a native deployment is the composition this exists for, and reading the
default would leave exactly that agent uncollapsed — announcing one surface while
executing another."
  (and (not nested)
       (eq (mode-for registry scope) :ptc)
       (not (equal name +run-code-name+))))

(defun resolve-execution (registry name scope nested &optional tool-set)
  "The definition that MAY EXECUTE for NAME, or NIL when the call must be rejected.

The registry view is presentation-agnostic; here a model-direct call under `ptc'
may only name the reserved transport, while a nested sub-dispatch may call any
visible tool.  Denial surfaces as UNKNOWN_TOOL through the executor, which is what
an absent definition does."
  (check-type registry tool-runtime-service)
  (check-type name string)
  (let ((tool (tool-runtime-executable registry name scope tool-set)))
    (when (and tool (not (%collapses-p registry name scope nested)))
      tool)))

;;; ---------------------------------------------------------------------------
;;; Projections
;;; ---------------------------------------------------------------------------

(defun schema-of (definition detach)
  "DEFINITION projected onto the one tool schema its consumers share.

The shape is `(:NAME TEXT :DESCRIPTION TEXT :PARAMETERS SCHEMA)', which is what
EIKONAL.HARNESS.CORE.SYSTEM-PROMPT's tool providers answer and what a request header carries
in its `:TOOLS' — one shape, as upstream has one interface.

DETACH decides whether the parameter object is snapshotted, which is what keeps
one assembly's mutations from reaching the next one's."
  (let ((name (%definition-name definition))
        (parameters (%tool-parameters definition)))
    (multiple-value-bind (detached present)
        (if detach (snapshot-json-value parameters) (values parameters t))
      (unless present
        (error 'not-lossless-before-projection-error
               :name name :subject "parameters" :projection "schema"))
      (append (list :name name
                    :description (%tool-description definition)
                    :parameters detached)
              ;; A definition that asks for deferred loading states it, and one
              ;; that does not stays the three-member shape every consumer reads.
              (when (%field definition "defer-loading")
                (list :defer-loading t))))))

(defun tool-runtime-all-definitions (registry)
  "Every tool definition registered anywhere in REGISTRY, deduplicated by name.

The registry's global layer is visited first, then each scope overlays; a name
first seen globally keeps that definition.  This is the inspection view an
exporter needs — ordinary execution still resolves one scope's chain."
  (let ((seen (make-hash-table :test #'equal))
        (definitions '()))
    (flet ((collect (layer)
             (dolist (cell (named-entries-entries (%tool-layer-tools layer)))
               (unless (gethash (car cell) seen)
                 (setf (gethash (car cell) seen) t)
                 (push (cdr cell) definitions)))))
      (let ((layers (%layers registry)))
        (collect (scoped-layers-global layers))
        (maphash (lambda (scope layer)
                   (declare (ignore scope))
                   (collect layer))
                 (scoped-layers-scoped layers))))
    (nreverse definitions)))

(defun tool-runtime-all-schemas (registry)
  "One model-facing schema per tool registered anywhere in REGISTRY.

Answers a vector in registration order; see TOOL-RUNTIME-ALL-DEFINITIONS for the
deduplication rule."
  (map 'vector (lambda (definition) (schema-of definition t))
       (tool-runtime-all-definitions registry)))

(defun tool-runtime-schemas (registry &optional scope tool-set)
  "One deep-cloned model-facing schema per visible tool, in view order.

TOOL-SET, when given, is the step's admission: the schemas are the ones that step
may call, which is what the PTC bindings are built from."
  (map 'vector (lambda (definition) (schema-of definition t))
       (mapcar #'cdr (if tool-set
                         (resolved-tool-set-view tool-set scope)
                         (tool-view-visible (view registry scope))))))

(defun %sdk-schema-of (definition)
  "DEFINITION projected onto the generated SDK contract's wire field names.

The SDK projection is the one consumer that keeps the upstream spelling: its
renderers read `name'/`description'/`parameters'/`output' by those names, because
what they emit is a typed stub of the WIRE schema rather than this port's own
tool-schema record."
  (let ((name (%definition-name definition)))
    (multiple-value-bind (parameters present) (snapshot-json-value (%tool-parameters definition))
      (unless present
        (error 'not-lossless-before-projection-error
               :name name :subject "parameters" :projection "SDK"))
      (multiple-value-bind (output output-present)
          (snapshot-json-value (%output-schema (%tool-output definition)))
        (unless output-present
          (error 'not-lossless-before-projection-error
                   :name name :subject "output schema" :projection "SDK"))
        (list "name" name
              "description" (%tool-description definition)
              "parameters" parameters
              "output" output)))))

(defun sdk-schemas (registry &optional scope tool-set)
  "Visible callable tools projected onto the generated PTC mode SDK contract.

Answers a LIST, which is what the two SDK renderers take: their own cases pass one,
and the section body is text, so the registry does the coercion rather than each
renderer.

TOOL-SET, when given, is the step's admission: a tool its condition excluded is not
a binding the generated program may call.

The reserved transport is excluded: it is the entry point, not a binding, and the
SDK section is what a program calls the rest through."
  (map 'list #'%sdk-schema-of
       (remove-if (lambda (definition) (equal +run-code-name+ (%definition-name definition)))
                  (mapcar #'cdr (if tool-set
                                    (resolved-tool-set-view tool-set scope)
                                    (tool-view-visible (view registry scope)))))))

(defun wire-schemas (registry &optional scope tool-set)
  "One scope's wire schemas and names, for prompt assembly and order validation.

TOOL-SET, when given, is the step's admission: a condition that excluded a tool
removes it from the declarations the model sees.  KNOWN-NAMES stays the whole
visible surface, because it answers order validation rather than availability — a
model naming an unadmitted tool must still be answered as an unknown tool, not as
a malformed prompt.

Restrictions do not make known tools invalid, but a mode collapse does: under
`ptc' the only name the model may call is the transport, while `both' offers every
known name plus it."
  (let* ((resolved (view registry scope))
         (visible (if tool-set
                      (resolved-tool-set-view tool-set scope)
                      (tool-view-visible resolved)))
         (mode (mode-for registry scope))
         (known (tool-view-known-names resolved)))
    (if (eq mode :native)
        ;; Declarations belong to the executor: the registry resolved what may be
        ;; called, the executor says how to present it.  KNOWN-NAMES stays the
        ;; registry's full surface, because order validation is about configuration
        ;; rather than about this step's admission.
        (list :schemas (getf (tool-executor-describe
                              (or (tool-runtime-executor registry)
                                  (error 'tool-executor-unavailable-error))
                              (mapcar #'cdr visible))
                             :schemas)
              :known-names known)
        (progn
          ;; The runtime language is validated BEFORE projecting: SCHEMA-OF reads
          ;; `run_code''s language-aware getters, whose own flavor-table guard
          ;; would otherwise surface first, and the renderer-table rejection is
          ;; the canonical assembly-time error.
          (require-ptc-runtime registry mode)
          (let ((schemas (map 'vector (lambda (definition) (schema-of definition nil))
                              (mapcar #'cdr visible))))
            (if (eq mode :ptc)
                (list :schemas (remove-if-not (lambda (schema) (equal +run-code-name+ (getf schema :name)))
                                              schemas)
                      :known-names (list +run-code-name+))
                (list :schemas schemas
                      :known-names (append known (list +run-code-name+)))))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun tool-runtime-register (registry ctx definition &optional options)
  "Register DEFINITION through CTX, answering the exact disposer that removes it.

OPTIONS may state `:WHEN', a predicate deciding whether this step's requests may
call the tool.  It receives the activation plist `(:agent :model-selection
:signal)' and is evaluated once per proposed step by TOOL-RUNTIME-RESOLVE; a
registration without one is unconditional.  Availability is a property of the
registration, not of the definition, because two deployments may mount the same
definition under different gates.

CTX decides the layer — the context-global one, or the one for CTX's scope — and
owns the registration: the port's answer for the original's traceable `this.ctx`,
which Cordis rebinds to the caller and which a Common Lisp call passes explicitly
(see EIKONAL.HARNESS.CORE.SYSTEM-PROMPT).  Passing a scoped context is what makes a tool
visible to that scope alone; a scoped tool shadows a global of the same name.

A duplicate within one layer and the reserved `run_code' name are refused here
rather than at dispatch."
  (let* ((name (%definition-name definition))
         (output (%tool-output definition)))
    (unless (and (json-object-p output)
                 (functionp (%field output "render"))
                 (let ((projector (%field output "presentation-meta")))
                   (or (null projector) (functionp projector))))
      (error 'tool-output-declaration-error :name name))
    (assert-supported-json-schema (%output-schema output))
    (let ((timeout (%field definition "timeout-ms")))
      (when (and (%stated-p definition "timeout-ms")
                 (or (not (%json-number-p timeout)) (not (plusp timeout))))
        (error 'tool-timeout-not-finite-error :name name)))
    ;; Reserved unconditionally: any agent may select a code mode for itself, so
    ;; a name free to take under the deployment default would become a collision
    ;; the moment a preset mounted.
    (when (equal name +run-code-name+)
      (error 'reserved-tool-name-error :name +run-code-name+))
    (let ((when (getf options :when)))
      (unless (or (null when) (functionp when))
        (error 'tool-when-not-callable-error :name name))
      (scoped-layers-effect (%layers registry) ctx
                            (lambda (layer)
                              (let ((undo (named-entries-insert
                                           (%tool-layer-tools layer) name definition)))
                                (when when
                                  (setf (gethash name (%tool-layer-conditions layer)) when))
                                (lambda ()
                                  (when when
                                    (remhash name (%tool-layer-conditions layer)))
                                  (funcall undo))))
                            :label "tools.register()"))))

(defun tool-runtime-restrict (registry ctx filter)
  "Restrict global tools for CTX's scope, answering the exact lifting disposer.

FILTER is a plist of `:ALLOW' (keep only these) and/or `:DENY' (remove these),
each a sequence of global tool names.  Empty filters, unknown names, scope-local
names, and the reserved transport name are refused; restrictions intersect and
scoped registrations stay visible.  The values are compiled here, so a caller that
mutates its own sequence afterwards cannot change the filter."
  (unless (scope-of ctx)
    (error 'restrict-unscoped-error))
  (when (and (not (%stated-p filter :allow)) (not (%stated-p filter :deny)))
    (error 'restrict-empty-filter-error))
  (let ((allow (and (%stated-p filter :allow) (copy-list (coerce (getf filter :allow) 'list))))
          (deny (and (%stated-p filter :deny) (copy-list (coerce (getf filter :deny) 'list)))))
    (when (member +run-code-name+ (append allow deny) :test #'equal)
      (error 'restrict-reserved-name-error :name +run-code-name+))
    (let ((known (tool-view-restrictable-names (view registry (scope-of ctx)))))
      (let ((unknown (remove-if (lambda (name) (gethash name known))
                                (append allow deny))))
        (when unknown
          (error 'restrict-unknown-global-tools-error
                 :unknown unknown
                 :known (let ((names (sort (loop for name being the hash-keys of known collect name) #'string<)))
                          (if names (format nil "~{~a~^, ~}" names) "(none)"))))))
    (scoped-layers-effect
     (%layers registry) ctx
     (lambda (layer)
       (anonymous-entries-append
        (%tool-layer-restrictions layer)
        (append (when (%stated-p filter :allow) (list :allow allow))
                (when (%stated-p filter :deny) (list :deny deny)))))
     :label "tools.restrict()")))

(defun tool-runtime-guard (registry ctx guard)
  "Register a monotonic guard after the extensible `tools/pre-execute' waterfall.

CTX decides the layer: a context-global one applies to every call, while a guard
registered through a scoped context applies only to that scope.  Any matching
guard may deny by returning a reason, while no guard can force-allow a call
another guard denied.  Answers the exact effect disposer, so an owner can nest it
in an ordered composite effect."
  (scoped-layers-effect (%layers registry) ctx
                        (lambda (layer)
                          (anonymous-entries-append (%tool-layer-guards layer) guard))
                        :label "tools.guard()"
                        :notify nil))

(defun guard-reason (registry exec)
  "The first monotonic denial from the global layer then EXEC's chain, farthest first."
  (let ((global (%layer-guard-reason (scoped-layers-global (%layers registry)) exec)))
    (when global (return-from guard-reason global)))
  (let ((agent (execution-agent (execution-from-plist exec))))
    (when agent
      (dolist (layer (scoped-layers-chain-layers (%layers registry) agent))
        (let ((reason (%layer-guard-reason layer exec)))
          (when reason (return reason)))))))

;;; ---------------------------------------------------------------------------
;;; Classification
;;; ---------------------------------------------------------------------------

(defun tool-runtime-execution-mode (registry input)
  "Classify a pending call through the caller's visible tool definition.

Only an exact T is parallel; an unknown, hidden, undeclared, invalid, or throwing
classifier is exclusive.  Fail-closed is the whole point: a tool that cannot say
whether it tolerates overlap must not be overlapped."
  (let ((tool (resolve-execution registry (getf input :name) (getf input :agent)
                                 (not (null (getf input :parent)))
                                 (getf input :tool-set))))
    (if (null tool)
        (list :kind :exclusive)
        (let ((classifier (%tool-is-concurrency-safe tool)))
          (if (null classifier)
              (list :kind :exclusive)
              (handler-case
                  (if (eq t (funcall classifier (getf input :arguments)))
                      (list :kind :parallel)
                      (list :kind :exclusive))
                (error () (list :kind :exclusive))))))))

