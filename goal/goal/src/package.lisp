;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `index.ts' carries the projection and the service,
;;;; `fold.ts' the strict decoder and the pure replay fold, and `runtime.ts' the
;;;; version constant plus the `GoalError' constructor.  A Common Lisp package has
;;;; no subpath exports, so everything the module publishes is exported from
;;;; here.  `types.ts' and `domain.ts' are pure declarations and are folded in;
;;;; `invariant.ts', `client.ts', and the test fixtures are not ported.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the session seam the log writer and the three event readers the fold
;;;; uses, the agent seam the live agent, its session, and the scoped dispatcher
;;;; the commit notifies through, the projection seam the definition builder, the
;;;; registration call, and the state reader, the llm seam the harness error the
;;;; domain's errors extend, and the json seam the empty object marker.

(defpackage #:eikonal.harness.goal.goal
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:cosmokit
                #:now-milliseconds)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error
                #:harness.error.code
                #:harness.error.message
                #:define-harness-error
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-seq
                #:event-type
                #:session-append
                #:session-id
                #:session-next-seq)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-dispatch-emit
                #:agent-events
                #:agent-id
                #:agent-registry-get
                #:agent-session)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:projection-handle-state-of
                #:session-projection-registry-state-of)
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

   ;; the service
   #:goal-service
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

   ;; the refusals this module authors itself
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
