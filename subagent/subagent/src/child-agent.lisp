;;;; child-agent.lisp --- shared in-process child composition
;;;;
;;;; Port of `packages/subagent/subagent/src/child-agent.ts'.  The
;;;; delegation-depth budget, the durable session metadata, the resolved child
;;;; `AgentOptions', the delegated policy seed, and the scoped setup a child
;;;; agent needs.  Both the one-shot provider driver and the continuation
;;;; manager compose children this way, so depth accounting, lineage stamping,
;;;; and delegation policy have one home.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A refusal is SUBAGENT-DEPTH-ERROR or DEPTH-SHAPE-ERROR
;;;;     The original's `SubagentDepthError' (a plain `Error' with two readable
;;;;     bounds) and the `RangeError' from `resolveChildDepth' become the two
;;;;     conditions errors.lisp already carries.
;;;;   The options are plists and the merge keeps later members winning
;;;;     `{...a, ...b, subagentDepth}' is a shallow merge in which B replaces A
;;;;     member by member.  A Common Lisp plist read by GETF answers its FIRST
;;;;     occurrence, so appending two plists would let the earlier member win;
;;;;     MERGE-OPTIONS rebuilds the accumulator instead, which preserves the
;;;;     original's precedence and its insertion order.
;;;;   A dropped member is REMF'd
;;;;     `delete resolved.reasoningEffort' removes an own property; the port
;;;;     removes the plist member with REMF.
;;;;   The roster-backed services are optional lookups
;;;;     `ctx.get('agentPresets')' and `ctx.get('permissionPresets')' are the
;;;;     documented opportunistic pattern, and both are looked up by name through
;;;;     the root context and answer NIL when unmounted, which is the same
;;;;     rosterless-deployment case the original admits.  `agentPresets' belongs
;;;;     to a package this port does not carry, so its generic is the only seam a
;;;;     later port would fill.  `permissionPresets' IS carried
;;;;     (EIKONAL.HARNESS.NATIVE.PERMISSION-PRESETS), so its name is imported from that
;;;;     package -- a context resolves a name by identity -- and the method below
;;;;     forwards to that package's own reader; the generic stays as the seam a
;;;;     test stands in for.  A second method on the legacy class keeps the same
;;;;     read working while the tree row still mounts the legacy provider.
;;;;   The two composition records are structures
;;;;     `ChildComposition' and `DelegatedPolicyOverrides' carry optional
;;;;     members whose only reader is one in-package caller, and no member can be
;;;;     a legitimate NIL, so a structure states presence as a non-NIL slot.
;;;;   `ChildCreateInputs' is type-only
;;;;     The interface only names inputs its callers already hold, so it has no
;;;;     runtime counterpart here.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; Optional composition services
;;; ---------------------------------------------------------------------------

(defconstant +agent-presets-service-name+
  eikonal.harness.preset.agent-preset-registry:+agent-presets-service-name+
  "The service name the agent-preset roster registers under.

The symbol comes from the registry package: a symbol spelled here would intern in
this package and never match the registration, which is how the first cut of the
seam silently answered NIL.  The runtime therefore depends on the registry for
this one name, not on the registry's behavior.")

(defun %optional-service (ctx name)
  "The service NAME CTX can reach, or NIL when none is mounted.

Read through the root context, the way every optional neighbour is: a caller's
own scope never injects these, so the scoped proxy would refuse rather than
answer the absent case."
  (cordis:context-get (cordis:context-root ctx) name :strict nil))

(defgeneric agent-presets-composed-preset (presets ctx)
  (:documentation
   "The agent preset CTX runs under according to the live roster PRESETS.
Answers NIL when PRESETS composes no per-session preset.")
  (:method (presets ctx)
    (declare (ignore presets ctx))
    nil))

(defgeneric agent-presets-compose-from (presets child-ctx parent-ctx)
  (:documentation
   "Compose CHILD-CTX by joining the preset PARENT-CTX runs under, in PRESETS.")
  (:method (presets child-ctx parent-ctx)
    (declare (ignore presets child-ctx parent-ctx))
    nil))

(defgeneric agent-presets-mount (presets child-ctx agent-preset)
  (:documentation
   "Compose CHILD-CTX from the explicit preset AGENT-PRESET in PRESETS.

A child that names its own preset does not join its parent's revision; the roster
mounts that preset for this child instead.")
  (:method (presets child-ctx agent-preset)
    (declare (ignore presets child-ctx agent-preset))
    nil))

(defgeneric permission-presets-current (presets session)
  (:documentation
   "The permission preset SESSION runs under according to the roster PRESETS.

The ported roster satisfies this through the method below; a deployment with no
roster answers NIL through the default method.")
  (:method (presets session)
    (declare (ignore presets session))
    nil))

(defmethod permission-presets-current ((presets permission-preset-service) session)
  "Read the ported permission roster through its own reader.

This port's seam is a generic so a test can stand in for the roster, and the
service name it is looked up under comes from that package: a symbol spelled here
would never match the registration."
  (permission-preset-service-current presets session))

(defmethod permission-presets-current
    ((presets eikonal.harness.interaction.permission-presets:permission-preset-service)
     session)
  "Read the legacy roster until the tree row mounts the native service.

A CLOS method specializes a class, so the native method above cannot see the
object the legacy row still provides.  This transitional method delegates through
the native protocol generic, whose legacy-class method is the native package's
bridge; it goes away with the legacy package."
  (permission-preset-service-current presets session))

;;; ---------------------------------------------------------------------------
;;; The recursion budget
;;; ---------------------------------------------------------------------------

(defun resolve-child-depth (parent max-depth)
  "Resolve the child's delegation depth from PARENT and enforce an optional cap.

The persisted parent header is the monotone floor, so a resumed parent cannot
delegate as if it were top-level.  MAX-DEPTH is the optional absolute cap, NIL
when absent.  Signals SUBAGENT-DEPTH-ERROR when the resolved depth exceeds it and
DEPTH-SHAPE-ERROR when the resolved depth leaves the safe-integer range."
  (let ((child-depth (1+ (delegation-depth-of parent))))
    (unless (%non-negative-safe-integer-p child-depth)
      (error 'depth-shape-error
             :message "subagent child depth exceeds the safe-integer range"))
    (when (and max-depth (> child-depth max-depth))
      (error 'subagent-depth-error
             :attempted-depth child-depth :max-depth max-depth))
    child-depth))

;;; ---------------------------------------------------------------------------
;;; Resolving the child's options
;;; ---------------------------------------------------------------------------

(defun %plist-set (plist key value)
  "PLIST with KEY bound to VALUE, keeping the order its members already have.

An absent KEY joins last, which is what `{...a, ...b}' does to the members B
adds; `(setf (getf …) …)' would push them onto the front instead and reverse the
insertion order the original's object literal carries."
  (let ((tail (loop for cell on plist by #'cddr
                    when (eq (car cell) key) return cell)))
    (if tail
        (progn (setf (cadr tail) value) plist)
        (append plist (list key value)))))

(defun merge-options (&rest plists)
  "Shallow-merge PLISTS; a later member replaces an earlier one.

The accumulator is rebuilt member by member rather than appended to, because GETF
answers a plist's first occurrence and appending would let the earlier member
win — the later value has to replace the earlier entry where it stands, and a new
entry has to follow every entry the earlier plists stated."
  (let ((result '()))
    (dolist (plist plists result)
      (loop for (key value) on plist by #'cddr
            do (setf result (%plist-set result key value))))))

(defun parent-agent-options-for-delegation (parent)
  "Resolve the parent values a child inherits from PARENT.

The latest request header owns provider, model, and reasoning effort after
request-time selection; creation options remain the fallback before the first
request and retain the configured output-token limit."
  (let ((config (getf (session-request-header (agent-session parent)) :config)))
    (if (null config)
        (copy-list (agent-options parent))
        (let ((created (copy-list (agent-options parent))))
          (remf created :provider)
          (remf created :model)
          (remf created :reasoning-effort)
          (merge-options created
                         (list :provider (getf config :provider)
                               :model (getf config :model))
                         (when (member :reasoning-effort config)
                           (list :reasoning-effort (getf config :reasoning-effort))))))))

(defun resolve-child-agent-options (parent requested child-depth)
  "Resolve the child's agent options for `ctx.agents.create()'.

The parent's provider/model, reasoning-effort, and max-tokens values are
inherited unless REQUESTED overrides them, stamped with the child's own
delegation depth.  Changing the route without naming an effort clears the
parent's route-owned effort so the selected model resolves its own default."
  (let* ((parent-options (parent-agent-options-for-delegation parent))
         (parent-provider (getf parent-options :provider))
         (parent-model (getf parent-options :model))
         (resolved (merge-options
                    (when (member :provider parent-options)
                      (list :provider parent-provider))
                    (when (member :model parent-options)
                      (list :model parent-model))
                    (when (member :reasoning-effort parent-options)
                      (list :reasoning-effort (getf parent-options :reasoning-effort)))
                    (when (member :max-tokens parent-options)
                      (list :max-tokens (getf parent-options :max-tokens)))
                    requested
                    (list :subagent-depth child-depth))))
    (when (and (or (not (equal (getf resolved :provider) parent-provider))
                   (not (equal (getf resolved :model) parent-model)))
               (or (null requested) (not (member :reasoning-effort requested))))
      (remf resolved :reasoning-effort))
    resolved))

;;; ---------------------------------------------------------------------------
;;; The child session's durable metadata
;;; ---------------------------------------------------------------------------

(defun child-session-meta (parent child-depth is-seeded &optional agent-preset cwd)
  "Build the child session's durable creation metadata for a delegation from PARENT.

The parent's workspace, its direct lineage, coarse product origin, the recursion
budget that must survive persistence, the seed boundary that separates inherited
parent history from child work, and the composition the child runs under.  The
preset is read from the parent's LIVE scope chain rather than from its header,
because a parent that switched preset while blank runs on the newer composition
and its header still names the older one.  IS-SEEDED is a Common Lisp truth
value."
  (let* ((parent-header (session-header (agent-session parent)))
         (presets (%optional-service (agent-ctx parent) +agent-presets-service-name+))
         (agent-preset (or agent-preset
                           (and presets
                                (agent-presets-composed-preset
                                 presets (agent-ctx parent))))))
    ;; CWD, when stated, is the directory the request resolved; otherwise the child
    ;; inherits the parent's own committed directory.
    (append (when (member :cwd parent-header)
              (list :cwd (or cwd (session-header-cwd parent-header))))
            (when agent-preset (list :agent-preset agent-preset))
            (list :parent-session (session-header-id parent-header)
                  :is-seeded (and is-seeded t)
                  ;; Navigation classification only; the descriptor remains the
                  ;; authority for mode and continuation capability.
                  :origin :subagent
                  ;; Durable: the recursion budget must survive persistence and resume.
                  :delegation-depth child-depth))))

;;; ---------------------------------------------------------------------------
;;; The child's scoped composition
;;; ---------------------------------------------------------------------------

(defparameter +subagent-delegation-context+
  (concatenate
   'string
   "You are a delegated subagent: your permission scope was fixed when you were started and cannot be "
   "widened from inside this session — operations that require approval are rejected automatically. "
   "When the task needs access beyond that scope, do not retry the denied operation; state the "
   "limitation in your reply so the delegating agent can handle it.")
  "Model-facing delegation-scope statement for every in-process child.

A runtime-context contribution rather than a system-prompt section, so the
deployment's system prompt stays uniform across parents and children.")

(defstruct (child-composition (:constructor make-child-composition
                                            (&key persona tool-filter agent-preset)))
  "The scoped composition a child agent's creation window applies.

PERSONA is a per-child persona shadowing the deployment persona, TOOL-FILTER the
per-child tool scoping, and AGENT-PRESET the preset the child was started with
rather than inheriting, each NIL when the child has none."
  (persona nil :read-only t)
  (tool-filter nil :read-only t)
  (agent-preset nil :read-only t))

(defun note-explicit-preset (child composition)
  "Record COMPOSITION's explicit preset on the child's log.

The selection is the same durable marker a root session writes when a preset is
chosen before its first turn, so a resume or fork rebuilds the composition the
child actually ran.  A child that inherited its parent's revision writes nothing:
the inheritance is re-derived from the parent."
  (let ((agent-preset (child-composition-agent-preset composition)))
    (when agent-preset
      (session-append (agent-session child) :agent-preset/selected
                      (list :agent-preset agent-preset)))
    nil))

(defun apply-child-composition (child-ctx parent composition)
  "Compose one child inside its creation window.

Join its parent's preset, register the fixed delegation-scope statement, then
apply the child's own shadowing persona section and tool restriction, all owned
by the child's scope and therefore invisible to its parent and siblings.
Creation and cold resume both pass through here.

The join comes first and the child's own registrations second, which is the order
the layering already implies — the nearest scope wins a name, and a per-child
restriction intersects with everything its chain admits — but stating it here
keeps the two steps from being read as independent."
  (let ((presets (%optional-service child-ctx +agent-presets-service-name+)))
    (when presets
      (let ((explicit (child-composition-agent-preset composition)))
        (if explicit
            (agent-presets-mount presets child-ctx explicit)
            (agent-presets-compose-from presets child-ctx (agent-ctx parent))))))
  (let ((prompts (cordis:context-get (cordis:context-root child-ctx)
                                     +system-prompt-service-name+ :strict nil)))
    (when prompts
      (system-prompt-context
       prompts child-ctx
       (list :name "subagent:delegation"
             :order (system-prompt-get-context-order prompts :subagent-delegation)
             :text +subagent-delegation-context+))
      (let ((persona (child-composition-persona composition)))
        (when persona
          (system-prompt-section
           prompts child-ctx
           (list :name "deployment:persona-prefix"
                 :order (system-prompt-get-section-order prompts :deployment-persona-prefix)
                 :text persona))))))
  (let ((filter (child-composition-tool-filter composition)))
    (when filter
      (let ((tools (cordis:context-get (cordis:context-root child-ctx)
                                       +tool-runtime-service-name+ :strict nil)))
        (when tools
          (tool-runtime-restrict tools child-ctx filter))))))

;;; ---------------------------------------------------------------------------
;;; The delegated policy seed
;;; ---------------------------------------------------------------------------

(defstruct (delegated-policy-overrides (:constructor make-delegated-policy-overrides
                                                          (&key permission-preset
                                                                sandbox-mode
                                                                approval-policy)))
  "Policy seeded onto a child session's log at the delegation boundary.

PERMISSION-PRESET is the shared-bundle preset identity when the parent currently
runs in Auto or Full access, SANDBOX-MODE the parent session's explicit
sandbox-mode override, and APPROVAL-POLICY `:never' whenever the approval
capability is composed.  Each is NIL when the capture had no such value."
  (permission-preset nil :read-only t)
  (sandbox-mode nil :read-only t)
  (approval-policy nil :read-only t))

(defun capture-delegated-policy-overrides (parent)
  "Capture the permission state to seed into one delegation.

Call synchronously before the child start's first await: a later parent switch
belongs to the parent's future, not to this child.  Auto and Full access
identities are inherited only through the in-process DSH path so either can
replace a stale same-bundle fork value.  Only the parent session's explicit
sandbox override is captured — never deployment defaults or one-shot grants — and
the approval policy is pinned to `:never' regardless of the parent's own policy."
  (let* ((ctx (agent-ctx parent))
         (session (agent-session parent))
         (presets (%optional-service ctx +permission-presets-service-name+))
         (preset (and presets (permission-presets-current presets session)))
         (policy (%optional-service ctx +sandbox-policy-service-name+))
         (approval (%optional-service ctx +approval-service-name+)))
    (make-delegated-policy-overrides
     :permission-preset (and (or (eq preset :auto) (eq preset :danger-full-access)) preset)
     :sandbox-mode (and policy (sandbox-policy-override-of policy session))
     :approval-policy (and approval :never))))

(defun append-delegated-policy-overrides (child-session overrides)
  "Append the captured delegation policy onto CHILD-SESSION's own log.

Each captured member lands as a `source: delegation' event inside the
unpublished creation window, so the child's effective policy is reconstructable
from its log alone.  Appends land after any fork seed, so fresh policy wins stale
seed state; later child switches still win over these events."
  (let ((mode (delegated-policy-overrides-sandbox-mode overrides)))
    (when mode
      (session-append child-session :sandbox/mode
                      (list :mode mode :source :delegation))))
  (let ((policy (delegated-policy-overrides-approval-policy overrides)))
    (when policy
      (session-append child-session :approval/policy
                      (list :policy policy :source :delegation))))
  (let ((preset (delegated-policy-overrides-permission-preset overrides)))
    (when preset
      (session-append child-session :permission/preset
                      (list :preset preset)))))
