;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `index.ts' carries the service and the mode vocabulary,
;;;; `escalation.ts' the approval choreography, `roots.ts' the writable-root
;;;; derivation, and `diagnostics.ts' the runner-failure classifiers.  `index.ts'
;;;; re-exports the last three, so the module is one namespace.
;;;;
;;;; EIKONAL.HARNESS.UTIL.VALUES:ASSERT-NEVER is imported rather than reached through a package
;;;; prefix: it is the exhaustiveness guard APPROVE-ESCALATION ends on.  The base of
;;;; the fail-closed condition, EIKONAL.HARNESS.LLM.LLM:HARNESS.ERROR, is written with its
;;;; prefix, the way EIKONAL.HARNESS.FS.FS writes it.
;;;;
;;;; `dsh-session' is a devDependency upstream for its `SessionId' type alone, and a
;;;; session id is a string here, so nothing is imported from EIKONAL.HARNESS.CORE.SESSION.

(defpackage #:eikonal.harness.native.sandbox
  (:use #:cl)
  (:import-from #:eikonal.harness.util.values
                #:assert-never)
  (:import-from #:eikonal.harness.native.host
                #:define-service)
  (:import-from #:eikonal.harness.native.service
                #:unimplemented-operation-condition
                #:unimplemented-operation-error-object-class
                #:unimplemented-operation-error-operation)
  (:export
   ;; the service and its seam
   #:+sandbox-service-name+
   #:sandbox-provider
   #:sandbox-confine

   ;; the fail-closed error
   #:+sandbox-unavailable-code+
   #:sandbox-unavailable-error
   #:make-sandbox-unavailable-error

   ;; the refusals this module authors
   #:sandbox-error
   #:sandbox-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation
   #:escalation-missing-justification-error
   #:escalation-orphan-justification-error
   #:escalation-blank-justification-error
   #:escalation-not-wider-error
   #:escalation-not-wider-error-target-name
   #:escalation-not-wider-error-effective-name
   #:escalation-without-approval-service-error
   #:escalation-without-approval-service-error-mode-name
   #:escalation-without-agent-error
   #:escalation-without-agent-error-mode-name
   #:escalation-unavailable-channel-error
   #:escalation-unavailable-channel-error-mode-name
   #:escalation-rejected-error
   #:escalation-rejected-error-subject
   #:escalation-rejected-error-mode-name
   #:escalation-cancelled-error
   #:escalation-cancelled-error-mode-name

   ;; the runtime-reported sandbox outcome
   #:sandbox-outcome
   #:sandbox-outcome-p
   #:sandbox-outcome-mode
   #:sandbox-outcome-denied
   #:sandbox-outcome-enforcement
   #:sandbox-outcome-runner-failed
   #:make-sandbox-outcome
   #:sandbox-outcome-from-plist
   #:sandbox-outcome-to-plist

   ;; the escalation vocabulary and choreography
   #:+wider-modes+
   #:+escalation-targets+
   #:validate-escalation-args
   #:sandbox-denial-marker
   #:escalation-hint-marker
   #:escalation-approver
   #:escalation-approver-request
   #:approve-escalation

   ;; the writable-root derivation
   #:canonical-path
   #:writable-roots

   ;; the runner diagnostics
   #:is-runner-spawn-failure
   #:classify-runner-failure
   #:matches-signature))
