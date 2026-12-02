;;;; package.lisp --- package definition for the native goal seam
;;;;
;;;; Port of EIKONAL.HARNESS.GOAL.GOAL.  One package for the module, because
;;;; upstream is one npm package with three source files: `index.ts' carries the
;;;; projection and the service, `fold.ts' the strict decoder and the pure replay
;;;; fold, and `runtime.ts' the version constant plus the `GoalError' constructor.
;;;; A Common Lisp package has no subpath exports, so everything the module
;;;; publishes is exported from here.  `types.ts' and `domain.ts' are pure
;;;; declarations and are folded in; `invariant.ts', `client.ts', and the test
;;;; fixtures are not ported.
;;;;
;;;; The package is the native port's own, and the native service protocol is USEd
;;;; because GOAL-SERVICE is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE
;;;; are specializations.
;;;;
;;;; Three families are imported rather than re-authored, because their identity
;;;; is what makes the transition work:
;;;;
;;;;   The service key and the durable constants
;;;;     +GOAL-SERVICE-NAME+ is the key a consumer resolves the service by, and a
;;;;     second package spelling the same name would intern a second symbol.  The
;;;;     adapter's `:provide' alist maps the native service onto this exact symbol,
;;;;     so both sides must name one key.  +GOAL-CHANGE-VERSION+,
;;;;     +GOAL-PROJECTION-KEY+, +DEFAULT-MAX-GOAL-ROUNDS+, and +MAX-SAFE-INTEGER+
;;;;     are durable or deployment vocabulary the source suite and the legacy
;;;;     service also import; sharing them keeps the numbers one object under both
;;;;     spellings and is why they are re-exported below.
;;;;
;;;;   The refusal family is imported, not re-authored
;;;;     The legacy service still signals the legacy conditions, and a native
;;;;     consumer catches them with the names this package exports.  Two packages
;;;;     spelling the same condition would be two classes, and no handler would
;;;;     catch the other one.
;;;;
;;;;   CORDIS:SERVICE-CTX is the only framework symbol imported
;;;;     The legacy protocol functions resolve everything through it; the bridge
;;;;     at the end of INDEX.LISP specializes it on the native class so a legacy
;;;;     caller holding a native service sees the same state.  No service is ever
;;;;     resolved through `cordis:context-get'.

(defpackage #:eikonal.harness.native.goal
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:cordis
                #:service-ctx)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:cosmokit
                #:now-milliseconds)
  (:import-from #:eikonal.harness.native.llm
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-seq
                #:event-type
                #:session-append
                #:session-id
                #:session-next-seq)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-dispatch-emit
                #:agent-events
                #:agent-id
                #:agent-registry-get
                #:agent-session)
  (:import-from #:eikonal.harness.native.session-projection
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.goal.goal
                ;; the key a consumer resolves the service by, and the durable
                ;; constants; re-exported so both packages name one value
                #:+goal-service-name+
                #:+goal-change-version+
                #:+goal-projection-key+
                #:+default-max-goal-rounds+
                #:+max-safe-integer+
                ;; the refusal family the legacy service still signals
                #:goal-error
                #:goal-error-code
                #:goal-agent-not-live-error
                #:goal-not-found-error
                #:goal-already-exists-error
                #:goal-stale-revision-error
                #:goal-invalid-objective-error
                #:goal-invalid-max-rounds-error
                #:goal-invalid-block-reason-error
                #:goal-invalid-edit-error
                #:goal-invalid-transition-error
                #:goal-fold-error
                #:goal-fold-error-message
                #:goal-replay-failure-error
                #:goal-replay-failure-error-message
                #:goal-projection-missing-error)
  (:export
   ;; protocol constants
   #:+goal-service-name+
   #:+goal-change-version+
   #:+goal-projection-key+
   #:+default-max-goal-rounds+
   #:+max-safe-integer+

   ;; the projection declaration
   #:+goal-config-schema+
   #:+goal-projection-definition+
   #:+goal-projection-schema+
   #:+goal-projection-state-schema+
   #:apply-goal-projection

   ;; the strict decoder and the pure replay fold
   #:goal-fold-state
   #:goal-fold-state-p
   #:goal-fold-state-goal
   #:goal-fold-state-rounds-started
   #:goal-fold-state-created-at
   #:goal-fold-state-updated-at
   #:goal-fold-state-last-ref
   #:goal-fold-state-seen-goal-ids
   #:empty-goal-fold-state
   #:decode-goal-change
   #:goal-change-ref
   #:apply-goal-change
   #:apply-goal-event
   #:fold-goal

   ;; the deployment defaults
   #:resolve-config
   #:resolve-max-goal-rounds

   ;; the native service, its constructor arguments, and the retained disposers
   #:goal-service
   #:make-goal-service
   #:goal-service-context
   #:goal-service-agents
   #:goal-service-projections
   #:goal-service-on
   #:goal-service-emit
   #:goal-service-configuration
   #:goal-service-resolved
   #:goal-service-runtime-states
   #:goal-service-projection-handle
   #:goal-service-disposers

   ;; the service and its members
   #:goal-service-get
   #:goal-service-disarm
   #:goal-service-create
   #:goal-service-edit
   #:goal-service-pause
   #:goal-service-resume
   #:goal-service-complete
   #:goal-service-block
   #:goal-service-clear
   #:goal-service-remote-export-create

   ;; the refusals this module re-exports, so one handler catches both spellings
   #:goal-error
   #:goal-error-code
   #:goal-agent-not-live-error
   #:goal-not-found-error
   #:goal-already-exists-error
   #:goal-stale-revision-error
   #:goal-invalid-objective-error
   #:goal-invalid-max-rounds-error
   #:goal-invalid-block-reason-error
   #:goal-invalid-edit-error
   #:goal-invalid-transition-error
   #:goal-fold-error
   #:goal-fold-error-message
   #:goal-replay-failure-error
   #:goal-replay-failure-error-message
   #:goal-projection-missing-error))
