;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with four
;;;; source files: `types.ts' carries the vocabulary, `brand.ts' the JobId brand,
;;;; `index.ts' the service seam, and `invariant.ts' a companion that belongs to
;;;; `dsh-invariants'.  Neither the brand nor the companion is ported (see the
;;;; index and vocabulary headers), and `index.ts' re-exports the other two, so
;;;; the module is one namespace.  The native service protocol is USEd because
;;;; JOB-REGISTRY is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are
;;;; specializations.
;;;;
;;;; Every name in the seam is now authored here: +JOBS-SERVICE-NAME+, the
;;;; JOB-COMPLETION structure and its operations, the condition family, the
;;;; vocabulary readers, the event stream, the archive-admission helpers, and the
;;;; fourteen protocol generics.  The retired EIKONAL.HARNESS.JOBS.JOBS package
;;;; is no longer a dependency, so there is one spelling of the key a consumer
;;;; resolves, the structure a producer settles, and the operations every
;;;; registry implements.
;;;;
;;;; The framework is not referenced at all: the seam's registrations take the
;;;; caller's context explicitly, so the one framework symbol this module used —
;;;; upstream's `defservice' — is replaced by DEFINE-SERVICE and nothing else
;;;; here names a framework package.

(defpackage #:eikonal.harness.native.jobs
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; events.lisp --- the registry's event stream
   #:job-event-stream
   #:make-job-event-stream
   #:job-event-stream-listeners
   #:job-event-stream-disposed-p
   #:event-matches-p
   #:job-events-subscribe
   #:job-events-publish
   #:job-events-dispose

   ;; the service name, re-exported so the tree's `:provide' mapping and every
   ;; consumer import name one symbol
   #:+jobs-service-name+

   ;; the native service and its constructor arguments
   #:job-registry
   #:make-job-registry
   #:job-registry-disposers

   ;; the service and its members
   #:job-registry-start
   #:job-registry-update-progress
   #:job-registry-list
   #:job-registry-get
   #:running-jobs
   #:job-activity-items
   #:job-registry-read
   #:job-registry-append-output
   #:job-registry-read-output
   #:job-registry-peek-output
   #:job-registry-claim-peeked-output
   #:job-registry-kill
   #:job-registry-wait
   #:job-registry-on-job-done
   #:job-registry-on-jobs-changed
   #:job-registry-attach-controller

   ;; one job's lifecycle vocabulary
   #:+job-statuses+
   #:+terminal-job-statuses+
   #:+job-outcome-statuses+
   #:job-status-p
   #:job-terminal-status-p
   #:job-outcome-status-p
   #:job-kill-result-p

   ;; one read-only projection
   #:job-snapshot-id
   #:job-snapshot-kind
   #:job-snapshot-label
   #:job-snapshot-output-limit-bytes
   #:job-snapshot-owner-session
   #:job-snapshot-status
   #:job-snapshot-detail
   #:job-snapshot-started-at
   #:job-snapshot-finished-at
   #:job-snapshot-reported

   ;; one producer declaration
   #:job-start-kind
   #:job-start-label
   #:job-start-output-limit-bytes
   #:job-start-owner
   #:job-start-run
   #:job-start-handle-p
   #:job-start-tool-call

   ;; one producer's terminal outcome and control hooks
   #:job-outcome-status
   #:job-outcome-detail
   #:job-outcome-output
   #:job-hooks-cancel
   #:job-hooks-done
   #:job-hooks-update-progress
   #:job-hooks-read-output

   ;; one read
   #:job-read-text
   #:job-read-snapshot

   ;; the synchronous stand-in for the producer's `done' promise
   #:job-completion
   #:job-completion-p
   #:make-job-completion
   #:job-completion-settled-p
   #:job-completion-settle
   #:job-completion-fail
   #:job-completion-listen
   #:job-completion-await
   #:job-completion-value
   #:job-completion-error

   ;; failures
   #:job-registry-error
   #:job-registry-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation
   #:abstract-job-registry-error
   #:job-event-listener-failed
   #:job-event-listener-failed-event
   #:job-event-listener-failed-cause))
