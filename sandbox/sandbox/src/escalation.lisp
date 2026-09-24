;;;; escalation.lisp --- the escalation vocabulary and choreography
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox/escalation (src/escalation.ts).
;;;;
;;;; The vocabulary and choreography every sandbox-enforcing tool family
;;;; (`dsh-tool-bash', `dsh-tool-fs') shares: the strictly-wider ladder, the
;;;; argument-pairing validation, the model-facing denial and hint markers, and
;;;; APPROVE-ESCALATION — the ordered fail-closed sequence that resolves a
;;;; `sandbox_permissions' request through a user-approval channel BEFORE anything
;;;; executes.  One home keeps the two families' approval ordering and verbatim
;;;; error texts from drifting apart.
;;;;
;;;; The channel is a minimal STRUCTURAL shape, not the approval service type: the
;;;; tool layer — which owns the agent, the call id, and the tool name — closes over
;;;; its own approval call and hands the closure down, so this package never depends
;;;; on the approval or agent packages.
;;;;
;;;; Nine differences from the original:
;;;;
;;;;   A mode is a keyword
;;;;     As in index.lisp.  The tables hold keywords and every model-facing text
;;;;     renders them through %MODE-NAME.
;;;;
;;;;   The outcome union is keywords
;;;;     `EscalationOutcome' is four strings upstream and four keywords here, so
;;;;     `case' can dispatch by EQL.  A tool layer reading the approval service's own
;;;;     outcome compares keywords to keywords.
;;;;
;;;;   The tables are an alist and a vector
;;;;     `WIDER_MODES' is a `Record<string, readonly SandboxMode[]>' and becomes an
;;;;     alist keyed by keyword, whose ABSENT row for a mode is the original's
;;;;     `undefined'; `ESCALATION_TARGETS' is an array and becomes a vector, this
;;;;     port's shape for a JSON array.
;;;;
;;;;   `undefined' is NIL
;;;;     The pairing validation tells an absent argument from a present one.  An
;;;;     empty string is present in both — only NIL is absence here, as it is for
;;;;     every optional member of this port.
;;;;
;;;;   `EscalationApprover' is a class plus a generic function
;;;;     The original's structural `{ request }' shape is an interface, and an
;;;;     interface is a class with a generic function over it in this port.  The base
;;;;     method signals, so a subclass that forgets to implement it fails loudly
;;;;     rather than answering NIL, which is not an outcome.
;;;;
;;;;   There is no asynchrony
;;;;     `approveEscalation' answers a promise upstream and its value here.  What the
;;;;     promise bought is that the approval channel may take human time before
;;;;     answering, and a synchronous function leaves that same freedom.
;;;;
;;;;   `trim()' is STRING-TRIM over the ASCII whitespace set
;;;;     JavaScript trims a wider class, including `\\v', `\\f', and Unicode spaces.
;;;;     A justification made only of those characters is refused here as a blank
;;;;     sentence, which is the outcome the original reaches.
;;;;
;;;;   `AbortSignal' is named in docstrings only
;;;;     The optional signal of an approval request is a
;;;;     DSH.UTIL.TIMEOUT:ABORT-SIGNAL, passed through untouched.  Nothing in this
;;;;     file reads it, so the type is named rather than imported.
;;;;
;;;;   `assertNever' is DSH.UTIL.VALUES:ASSERT-NEVER
;;;;     The exhaustiveness guard the outcome switch ends on is the port's own,
;;;;     imported rather than re-implemented.

(in-package #:dsh.sandbox.sandbox)

;;; ---------------------------------------------------------------------------
;;; The ladder and the target vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +wider-modes+
  '((:read-only . #(:workspace-write :danger-full-access))
    (:workspace-write . #(:danger-full-access)))
  "The strictly-wider table: what a call whose effective mode is the key may
escalate TO.

An alist keyed by keyword, and a mode with no row — :DANGER-FULL-ACCESS — is the
original's `undefined' row, which is what makes every escalation from it fail
closed.

Checked at EXECUTION, never baked into a tool schema: the schema's enum is
+ESCALATION-TARGETS+, because schemas are registry-global while the effective mode
is per-call truth.

A parameter rather than a constant: SBCL compares a constant's new value with the
old one by EQL when it reloads a fasl, and a list built by the reader is a fresh
cons each time.")

(defparameter +escalation-targets+ #(:workspace-write :danger-full-access)
  "The closed escalation-target vocabulary: every mode a call could ever escalate
TO (:READ-ONLY is the floor; nothing escalates to it).

Advertised whenever the mounted capability confines: cutting the enum down to the
modes wider than the composition's DEFAULT would strand a session whose effective
mode sits below it (a :DANGER-FULL-ACCESS default would advertise nothing while a
narrower-switched session stays confined with no lever).")

;;; ---------------------------------------------------------------------------
;;; The argument pairing
;;; ---------------------------------------------------------------------------

(defun validate-escalation-args (sandbox-permissions justification)
  "Validate the escalation argument pairing a tool schema cannot express.

SANDBOX-PERMISSIONS and JUSTIFICATION travel together — an approval prompt without a
reason, or a reason driving nothing, is a malformed ask — and the justification must
be a non-empty sentence.

NIL means the argument was ABSENT; an empty string is present, which is what makes
`(validate-escalation-args \"\" NIL)' a refusal.  Signals a plain error, because a
malformed ask is a programming error at the tool boundary rather than a failure a
caller routes on."
  (when (and sandbox-permissions (null justification))
    (error "invalid escalation: sandbox_permissions requires a justification"))
  (when (and justification (null sandbox-permissions))
    (error "invalid escalation: justification is only valid together with sandbox_permissions"))
  (when (and justification
             (zerop (length (string-trim +whitespace+ justification))))
    (error "invalid justification: expected a non-empty sentence")))

;;; ---------------------------------------------------------------------------
;;; What the model sees
;;; ---------------------------------------------------------------------------

(defun sandbox-denial-marker (mode)
  "The model-facing denial marker for MODE.

The one vocabulary both enforcing families teach and report, so the model
recognizes a policy denial identically whether the kernel refused a bash file
effect or the filesystem provider's fence refused a mutation.

Answers the marker line, exactly as the model sees it."
  (format nil "[sandbox: file access denied under ~a mode]" (%mode-name mode)))

(defun escalation-hint-marker (subject)
  "The same-turn escalation hint that rides a denial when the composition
advertises the escalation fields.

The nudge lives at the decision point so the sanctioned retry does not depend on
the model recalling the tool description.  SUBJECT is the family's noun for the
denied action (`command' for bash, `operation' for a filesystem mutation).

Answers the hint line, exactly as the model sees it."
  (format nil "[sandbox: escalation available — retry this exact ~a once with sandbox_permissions (the narrowest wider mode that suffices) + justification; the approval prompt asks the user]"
          subject))

;;; ---------------------------------------------------------------------------
;;; The approval channel
;;; ---------------------------------------------------------------------------

(defclass escalation-approver ()
  ()
  (:documentation
   "The minimal approval-request shape APPROVE-ESCALATION needs.

Structurally the approval seam's own service, so a tool layer's approval object
satisfies it by subclassing and implementing ESCALATION-APPROVER-REQUEST.  The class
carries no state of its own: what a channel needs to know travels in the request."))

(defgeneric escalation-approver-request (approver request)
  (:documentation
   "Ask the human to approve one action, answering a closed outcome keyword.

REQUEST is the audit-self-contained plist

  (:AGENT A :TOOL-NAME TEXT :CALL-ID ID :REASON TEXT [:SIGNAL SIGNAL])

the calling agent, the tool, the call id, the reason shown to the user, and, when
the tool execution carries one, the DSH.UTIL.TIMEOUT:ABORT-SIGNAL the ask rides.

Answers one of :ALLOWED-ONCE, :REJECTED, :CANCELLED, or :UNAVAILABLE — the closed
outcome vocabulary, structurally identical to the approval seam's own, so an
approval service's answer is usable here without this package importing it.")
  (:method ((approver escalation-approver) request)
    (declare (ignore request))
    (%unimplemented approver 'request)))

;;; ---------------------------------------------------------------------------
;;; The choreography
;;; ---------------------------------------------------------------------------

(defun approve-escalation (request approval)
  "Resolve a sandbox permission request before execution.

REQUEST is the escalation to judge:

  (:REQUESTED-MODE MODE :JUSTIFICATION TEXT :EFFECTIVE-MODE MODE :SUBJECT TEXT)

:REQUESTED-MODE is the target mode, :EFFECTIVE-MODE the call's current mode (session
override ?? composition default), :JUSTIFICATION the model's one-sentence reason,
shown verbatim to the user inside the audit reason, and :SUBJECT the family's noun
for the escalated action in user-facing texts.

APPROVAL is the approval ingredients the tool holds:

  (:APPROVER APPROVER :AGENT A :CALL-ID ID :TOOL-NAME TEXT [:SIGNAL SIGNAL])

Repeating the call's effective mode answers it without approval.  A strictly wider
mode requires approval and applies only to this call.  Narrower or unsupported
targets, a missing approval service or agent for widening, and non-grant outcomes
all signal before execution.

Answers the granted mode, consumed by the one call that asked."
  (let ((mode (getf request :requested-mode))
        (effective (getf request :effective-mode))
        (justification (getf request :justification))
        (subject (getf request :subject)))
    (when (equal mode effective)
      (return-from approve-escalation effective))
    ;; Strict widening is an EXECUTION check against the call's effective mode —
    ;; deliberately not a schema constraint (the enum is the closed target
    ;; vocabulary; the effective mode is per-call truth).
    (unless (find mode (cdr (assoc effective +wider-modes+)) :test #'eq)
      (error "sandbox escalation to \"~a\" is not strictly wider than this call's current \"~a\" mode"
             (%mode-name mode) (%mode-name effective)))
    (let ((approver (getf approval :approver))
          (agent (getf approval :agent)))
      (unless approver
        (error "sandbox escalation to \"~a\" requires approval, but no approval service is composed"
               (%mode-name mode)))
      (unless agent
        (error "sandbox escalation to \"~a\" requires approval, but the call has no agent to route it through"
               (%mode-name mode)))
      ;; Self-contained for the audit trail: the approval store keeps this reason,
      ;; and the target mode is part of the grant's identity.
      (let ((outcome
             (escalation-approver-request
              approver
              (list* :agent agent
                     :tool-name (getf approval :tool-name)
                     :call-id (getf approval :call-id)
                     :reason (format nil "escalate sandbox to ~a: ~a"
                                     (%mode-name mode) justification)
                     (when (getf approval :signal)
                       (list :signal (getf approval :signal)))))))
        (case outcome
          ;; The schema enum already pinned MODE to the closed target vocabulary;
          ;; the check above proved it is strictly wider.
          (:allowed-once mode)
          (:rejected
           (error "the user rejected escalating this ~a to \"~a\""
                  subject (%mode-name mode)))
          (:cancelled
           (error "approval for escalating to \"~a\" was cancelled"
                  (%mode-name mode)))
          (:unavailable
           (error "sandbox escalation to \"~a\" requires approval, but no approval channel is available"
                  (%mode-name mode)))
          (t (assert-never outcome "EscalationOutcome")))))))
