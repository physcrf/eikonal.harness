;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the agent registry, the session store, and the scope chain.  The
;;;; job vocabulary and the service key come from the native seam, so a case
;;;; reads exactly what a native consumer reads.

(defpackage #:eikonal.harness.native.jobs-local/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.jobs-local
                #:output-ring
                #:make-output-ring
                #:ring-append
                #:ring-read-from
                #:ring-trim
                #:utf8-tail
                #:output-ring-total
                #:output-ring-earliest
                #:output-ring-retained-bytes
                #:job-registry-append-output
                #:job-registry-read
                #:job-registry-peek-output
                #:job-registry-claim-peeked-output
                #:local-job-registry
                #:make-local-job-registry
                #:local-job-registry-configuration
                #:+task-wait-timeout+
                #:+default-max-concurrent-jobs-per-owner+
                #:+max-safe-integer+
                #:make-jobs-local-config
                #:max-concurrent-jobs-per-owner
                #:job-registry-append-output
                #:job-registry-read-output
                #:local-job-registry-wait-resolver-count
                #:jobs-local-error
                #:unknown-job-error
                #:unknown-job-error-id
                #:job-foreign-access-error
                #:empty-job-kind-error
                #:empty-job-label-error
                #:invalid-output-limit-error
                #:job-limit-error
                #:no-job-controller-error
                #:missing-agent-registry-error
                #:stale-job-owner-error
                #:invalid-wait-timeout-error
                #:wait-aborted-error)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-registry
                #:job-registry-start
                #:job-registry-list
                #:job-registry-get
                #:job-registry-update-progress
                #:job-registry-read
                #:job-registry-kill
                #:job-registry-wait
                #:job-registry-on-job-done
                #:job-registry-on-jobs-changed
                #:job-registry-attach-controller
                #:job-snapshot-id
                #:job-snapshot-kind
                #:job-snapshot-label
                #:job-snapshot-output-limit-bytes
                #:job-snapshot-owner-session
                #:job-snapshot-status
                #:job-snapshot-detail
                #:job-snapshot-finished-at
                #:job-snapshot-reported
                #:job-read-text
                #:job-read-snapshot
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-fail)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-registry
                #:agent-registry-register
                #:agent-registry-get)
  (:import-from #:eikonal.harness.native.session
                #:session-create)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx
                #:scope-dispose
                #:bind-scope-parent)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p)
  (:export #:run-tests))
