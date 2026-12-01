;;;; control-types.lisp --- the client-safe catalog and control vocabulary
;;;;
;;;; Port of `packages/subagent/subagent/src/control-types.ts'.
;;;;
;;;; Upstream this file is type declarations and one `declare module' block, so it
;;;; has no runtime presence.  What survives is the vocabulary: the closed unions
;;;; a catalog row and a control request are written with, and the wire failure
;;;; codes the Remote surface answers with.
;;;;
;;;; Which of those vocabularies are exported follows what the original exports.
;;;; The row kinds, the row reasons, the activity sample, and the `subagent/*'
;;;; failure codes are exported, because the types carrying those spellings are
;;;; exported types a consumer routes on.  The `gateway/*' codes are not: that
;;;; vocabulary is the Remote gateway protocol's, owned by another package
;;;; upstream, and it is listed here only to spell what this port's own refusals
;;;; answer.  Both lists are pinned by the suite, so a vocabulary that drifts from
;;;; what the surface answers fails a test rather than being silently stale.
;;;;
;;;; The row:
;;;;
;;;;   child row       (:kind :child :id "child" :activity :running|:inactive
;;;;                     :has-children nil|t :mode :one-shot [:label "x"])
;;;;                    or `:mode :continuable :label "x"' with a label always.
;;;;   diagnostic row  (:kind :diagnostic :id "child" :reason :corrupt|:unsupported|:unavailable)
;;;;
;;;; A served `subagent' identity produces a `child' row; a settled candidate the
;;;; fold served no identity for produces a `diagnostic' one; a running candidate
;;;; without one is omitted, because its descriptor may not be appended yet.  The
;;;; `:unsupported' reason is never produced; it stays in the union for consumers
;;;; that route on it.
;;;;
;;;; The control request:
;;;;
;;;;   prompt request  (:request-id "r" :parent-session-id "p" :child-session-id "c"
;;;;                     :mode :continuable :delivery :queue|:steer :content #(…)
;;;;                     [:client-time-zone "Asia/Shanghai"])
;;;;   receipt         (:message-id "m")  /  (:accepted t)
;;;;
;;;; `SubagentPromptRequestId' is the Session Controller's `session-request-id'
;;;; brand; a brand is an identity cast, so it stays the string here.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The closed row vocabularies
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-list-entry-kinds+ '(:child :diagnostic)
  :test #'equalp
  :documentation "The two kinds of row a durable direct-child listing produces.")

(alexandria:define-constant +subagent-list-entry-reasons+ '(:corrupt :unsupported :unavailable)
  :test #'equalp
  :documentation "The closed reasons a diagnostic row carries.

`:CORRUPT' is a settled candidate whose projection fold served no identity, or
one whose log makes a registered unit's fold throw.  `:UNAVAILABLE' is a
candidate whose Session observation was absent or transiently unreadable, which
the next listing retries.  `:UNSUPPORTED' is never produced.")

(alexandria:define-constant +subagent-list-entry-activities+ '(:running :inactive)
  :test #'equalp
  :documentation "The two ways a reader may sample a child's liveliness.

Neither encodes a durable outcome, and a continuable child may still reject
delivery as an ownership conflict.")

;; `+SUBAGENT-DELIVERIES+' is INBOX.LISP's, where the delivery point that reads
;; it lives.

;;; ---------------------------------------------------------------------------
;;; The wire failure codes
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-control-gateway-codes+ '(:bad-request :cancelled :internal)
  :test #'equalp
  :documentation "The `gateway/*' codes a refused control method may answer with.")

(alexandria:define-constant +subagent-control-error-codes+ '("subagent/invalid-time-zone"
    "subagent/parent-unavailable"
    "subagent/not-resumable"
    "subagent/unauthorized"
    "subagent/attachment-invalid"
    "subagent/delivery-unavailable"
    "subagent/projections-unavailable")
  :test #'equalp
  :documentation "The stable failure codes the subagent control surface answers with, spelled
as the wire carries them: a slash-separated code string, not a keyword.")
