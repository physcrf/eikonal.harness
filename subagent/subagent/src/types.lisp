;;;; types.lisp --- the seam's consumer-facing contracts
;;;;
;;;; Port of `packages/subagent/subagent/src/types.ts'.  The request, result,
;;;; capability, run, and provider contracts the seam and its backends share,
;;;; plus the `subagent/start' and `subagent/end' payloads plugins and hosts
;;;; observe.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The brand is an identity function
;;;;     `SubagentRunId()' is `return id as SubagentRunId'; a brand is a
;;;;     type-level device with no runtime counterpart, so SUBAGENT-RUN-ID
;;;;     returns its argument unchanged and validates nothing.  See
;;;;     EIKONAL.HARNESS.INTERACTION.COMMANDS, which ports `brand.ts' the same way.
;;;;   A request, a result, and a provider are plists
;;;;     The original's interfaces are object literals; here a Lisp-facing value
;;;;     is a plist, keyed by keyword kebab-case, as EIKONAL.HARNESS.JOBS.JOBS keys a
;;;;     JobOutcome.  An optional member is stated only when present, so
;;;;     `KEY in object' is `(member key plist)'.
;;;;   The observed lifecycle payloads are keyword-keyed plists
;;;;     A `SubagentRunInfo' and a `SubagentRunEndInfo' are handed to the event
;;;;     plumbing, so they follow this port's durable-value convention: a plist
;;;;     keyed by keyword kebab-case (`:run-id', `:provider', `:id', `:local',
;;;;     `:stop-reason', `:last-assistant-message'), which the persistence
;;;;     boundary spells as a downcased key.  An absent optional member is
;;;;     omitted, so `lastAssistantMessage?' is a membership test.
;;;;   A `SubagentRun' is a structure
;;;;     It carries two functions (`result' and `dispose') beside its identity,
;;;;     so a structure names its slots and gives the predicate and readers
;;;;     something to check.  The result slot holds the promise stand-in
;;;;     EIKONAL.HARNESS.JOBS.JOBS:JOB-COMPLETION (see run-settlement.lisp).
;;;;   A capability set is a plist of flags
;;;;     `SubagentCapabilities' is five booleans with no other content, so it is
;;;;     a plist keyed by keyword kebab-case and the readers are the `<name>-p'
;;;;     predicates the port uses for booleans.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The run identity brand
;;; ---------------------------------------------------------------------------

(defun subagent-run-id (id)
  "Brand ID as a SubagentRunId, answering it unchanged.

The original returns `id as SubagentRunId'; a brand is a type-level device with
no runtime counterpart, so this is the identity and performs no validation.  ID
is the parent-scoped run identity, equal to the child session id for a local run."
  id)

;;; ---------------------------------------------------------------------------
;;; The closed stop-reason vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-stop-reasons+ '(:completed :aborted :error :max-tokens :refusal)
  :test #'equalp
  :documentation "Why a subagent run ended, the original's SubagentStopReasonMap keys.

Merge-extensible upstream, so a backend may answer a reason outside this set and
SUBAGENT-STOP-REASON-P is a membership test rather than a closed check.")

(defun subagent-stop-reason-p (reason)
  "Whether REASON is one of the known stop reasons."
  (and (member reason +subagent-stop-reasons+) t))

;;; ---------------------------------------------------------------------------
;;; One terminal result
;;; ---------------------------------------------------------------------------

(defun make-subagent-result (&key output stop-reason structured structured-p
                                    diagnostic diagnostic-p)
  "Build a SubagentResult plist.

OUTPUT is the child's final assistant content blocks (a vector), and STOP-REASON
is the reason the run ended.  STRUCTURED, when present, is the value a requested
output schema was satisfied with; DIAGNOSTIC, when present, is the provider's
non-assistant failure detail.  Each optional member is stated only when present:
the flags force a member whose value is NIL (JSON false, or the null sentinel) to
be carried as stated rather than omitted."
  (append (list :output output :stop-reason stop-reason)
          (when (or structured-p (not (null structured))) (list :structured structured))
          (when (or diagnostic-p (not (null diagnostic))) (list :diagnostic diagnostic))))

(defun subagent-result-output (result)
  "The child's final assistant output blocks."
  (getf result :output))

(defun subagent-result-structured-p (result)
  "Whether RESULT carries a structured value."
  (and (member :structured result) t))

(defun subagent-result-structured (result)
  "RESULT's structured value, or NIL when it carries none."
  (getf result :structured))

(defun subagent-result-diagnostic-p (result)
  "Whether RESULT carries a provider-authored diagnostic."
  (and (member :diagnostic result) t))

(defun subagent-result-diagnostic (result)
  "RESULT's provider-authored failure detail, or NIL."
  (getf result :diagnostic))

(defun subagent-result-stop-reason (result)
  "Why RESULT's run ended."
  (getf result :stop-reason))

;;; ---------------------------------------------------------------------------
;;; One published run handle
;;; ---------------------------------------------------------------------------

(defstruct (subagent-run (:constructor make-subagent-run (&key run-id local-agent result dispose)))
  "One published ONE-SHOT child handle.

RUN-ID is the parent-scoped run id, LOCAL-AGENT the exact published in-process
child or NIL for a remote run, RESULT the completion that settles with the
terminal SubagentResult, and DISPOSE the idempotent cancellation-and-release
function."
  (run-id nil)
  (local-agent nil)
  (result nil)
  (dispose nil))

;;; ---------------------------------------------------------------------------
;;; The start-time capabilities
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-capability-keys+ '(:agent-options :output-schema :depth-limit :tool-filter :persona :agent-preset)
  :test #'equalp
  :documentation "The capability flags a provider declares, one per SubagentStartRequest option.")

(defun make-subagent-capabilities (&key agent-options output-schema depth-limit tool-filter persona
                                        agent-preset)
  "Build a SubagentCapabilities plist from its six flags.

Each flag corresponds one-to-one to a SubagentStartRequest option: :DEPTH-LIMIT
to `maxDepth', the rest by name.  A NIL flag is stated as NIL — the record's
member is present and false, which is what the port's plist reading makes of the
original's `false'."
  (list :agent-options (and agent-options t)
        :output-schema (and output-schema t)
        :depth-limit (and depth-limit t)
        :tool-filter (and tool-filter t)
        :persona (and persona t)
        :agent-preset (and agent-preset t)))

(defun subagent-capabilities-p (capabilities)
  "Whether CAPABILITIES is a capability plist."
  (and (listp capabilities)
       (loop for key in +subagent-capability-keys+
             always (member key capabilities))
       t))

(defun subagent-capabilities-agent-options-p (capabilities)
  "Whether CAPABILITIES admits AgentOptions overrides."
  (and (getf capabilities :agent-options) t))

(defun subagent-capabilities-output-schema-p (capabilities)
  "Whether CAPABILITIES admits a requested output schema."
  (and (getf capabilities :output-schema) t))

(defun subagent-capabilities-depth-limit-p (capabilities)
  "Whether CAPABILITIES admits a delegation-depth cap."
  (and (getf capabilities :depth-limit) t))

(defun subagent-capabilities-tool-filter-p (capabilities)
  "Whether CAPABILITIES admits child tool scoping."
  (and (getf capabilities :tool-filter) t))

(defun subagent-capabilities-persona-p (capabilities)
  "Whether CAPABILITIES admits a per-child persona."
  (and (getf capabilities :persona) t))

(defun subagent-capabilities-agent-preset-p (capabilities)
  "Whether CAPABILITIES admits a requested agent preset."
  (and (getf capabilities :agent-preset) t))

;;; ---------------------------------------------------------------------------
;;; One registered provider
;;; ---------------------------------------------------------------------------

(defun make-subagent-provider (&key name capabilities inherits-parent-context
                                   agent-route-defaults start prepare-continuable)
  "Build a SubagentProvider plist.

NAME is the unique registry name; CAPABILITIES its start-time capability set;
INHERITS-PARENT-CONTEXT whether the child sees the parent's completed-turn
prefix; AGENT-ROUTE-DEFAULTS an optional detached `(:provider … :model …)'
static route; START the one-shot starter; and PREPARE-CONTINUABLE the optional
continuable-creation contribution whose presence IS the capability."
  (list :name name
        :capabilities capabilities
        :inherits-parent-context (and inherits-parent-context t)
        :agent-route-defaults agent-route-defaults
        :start start
        :prepare-continuable prepare-continuable))

(defun subagent-provider-p (provider)
  "Whether PROVIDER is a provider plist, told apart by its starter."
  (and (listp provider) (functionp (getf provider :start)) t))

(defun subagent-provider-name (provider)
  "PROVIDER's unique registry name."
  (getf provider :name))

(defun subagent-provider-capabilities (provider)
  "PROVIDER's declared start-time capabilities."
  (getf provider :capabilities))

(defun subagent-provider-inherits-parent-context-p (provider)
  "Whether PROVIDER's children see the parent's completed-turn prefix."
  (and (getf provider :inherits-parent-context) t))

(defun subagent-provider-agent-route-defaults (provider)
  "PROVIDER's static provider/model route, or NIL."
  (getf provider :agent-route-defaults))

(defun subagent-provider-start (provider)
  "PROVIDER's one-shot starter: a function of one ResolvedSubagentStartRequest."
  (getf provider :start))

(defun subagent-provider-prepare-continuable (provider)
  "PROVIDER's continuable-creation contribution, or NIL.

Method presence IS the capability: a provider without it cannot serve a
continuable start."
  (getf provider :prepare-continuable))

;;; ---------------------------------------------------------------------------
;;; The observed lifecycle payloads
;;; ---------------------------------------------------------------------------

(defun subagent-run-info-run-id (info)
  "The unique identity INFO shares with its paired terminal event."
  (getf info :run-id))

(defun subagent-run-info-provider (info)
  "The provider name recorded when INFO's child was first created."
  (getf info :provider))

(defun subagent-run-info-id (info)
  "INFO's child agent id."
  (getf info :id))

(defun subagent-run-info-local-p (info)
  "Whether INFO's run had a local child when start fulfilled."
  (and (getf info :local) t))

(defun subagent-run-end-info-run-id (info)
  "The unique identity INFO shares with its paired start event."
  (getf info :run-id))

(defun subagent-run-end-info-provider (info)
  "The provider name INFO's paired start event carried."
  (getf info :provider))

(defun subagent-run-end-info-id (info)
  "INFO's child agent id."
  (getf info :id))

(defun subagent-run-end-info-local-p (info)
  "Whether INFO's run had a local child when start fulfilled."
  (and (getf info :local) t))

(defun subagent-run-end-info-stop-reason (info)
  "INFO's terminal stop reason."
  (getf info :stop-reason))

(defun subagent-run-end-info-last-assistant-message (info)
  "INFO's final assistant output blocks, or NIL when absent."
  (getf info :last-assistant-message))
