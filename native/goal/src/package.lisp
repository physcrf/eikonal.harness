;;;; package.lisp --- package definition for the native goal seam
;;;;
;;;; The one package of the goal seam.  Upstream is one npm package with three
;;;; source files: `index.ts' carries the projection and the service, `fold.ts'
;;;; the strict decoder and the pure replay fold, and `runtime.ts' the version
;;;; constant plus the `GoalError' constructor.  A Common Lisp package has no
;;;; subpath exports, so everything the module publishes is exported from here.
;;;; `types.ts' and `domain.ts' are pure declarations and are folded in;
;;;; `invariant.ts', `client.ts', and the test fixtures are not ported.
;;;;
;;;; The package is the native port's own, and the native service protocol is USEd
;;;; because GOAL-SERVICE is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE
;;;; are specializations.
;;;;
;;;; Everything the module publishes is defined here: the service key
;;;; +GOAL-SERVICE-NAME+, the durable constants, the deployment default, and the
;;;; whole refusal family.  Nothing is imported from a second goal package; the
;;;; only framework symbol imported is HOST:SERVICE-CTX, which the service
;;;; answers from its constructor argument.

(defpackage #:eikonal.harness.native.goal
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-array
    #:schema-const
    #:schema-default
    #:schema-min
    #:schema-natural
    #:schema-number
    #:schema-object
    #:schema-step
    #:schema-string
    #:schema-transform
    #:schema-union
    #:validation-error)
  (:import-from #:host
                #:service-ctx)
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
                #:define-harness-error
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.native.session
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
  (:export
   ;; protocol constants
   #:+goal-service-name+
   #:+goal-change-version+
   #:+goal-projection-key+
   #:+default-max-goal-rounds+
   #:+max-safe-integer+

   ;; the projection declaration
   #:goal-config
   #:make-goal-config
   #:goal-config-default-max-goal-rounds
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
