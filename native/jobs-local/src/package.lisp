;;;; package.lisp --- package definition
;;;;
;;;; Port of the package head of `jobs/jobs-local/src/index.ts'.  One package for
;;;; the module, because upstream is one npm package with one source file.
;;;;
;;;; The native jobs seam lends the service this module implements and the
;;;; vocabulary it reads, the scope layer store the owner-relative tables, the
;;;; agent registry the live owner a job belongs to, and the timeout package the
;;;; bounded wait and its cancellation.  The seam is the NATIVE one: its
;;;; JOB-REGISTRY class is a plain native service, so this provider can inherit it
;;;; without any class being activated twice by the compat adapter's provide.
;;;;
;;;; The framework is named only where an owner effect is attached to a Cordis
;;;; agent scope; no service and no configuration is resolved through it.

(defpackage #:eikonal.harness.native.jobs-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid
                #:string-to-octets)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-registry
                #:job-registry-start
                #:job-registry-update-progress
                #:job-registry-list
                #:job-registry-get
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
                #:job-terminal-status-p
                #:job-start-kind
                #:job-start-tool-call
                #:job-start-label
                #:job-start-output-limit-bytes
                #:job-start-owner
                #:job-start-run
                #:job-start-handle-p
                #:job-outcome-status
                #:job-outcome-detail
                #:job-outcome-output
                #:job-hooks-cancel
                #:job-hooks-done
                #:job-hooks-read-output
                #:job-snapshot-id
                #:job-snapshot-status
                #:make-job-completion
                #:job-completion-listen
                #:job-completion-settle
                #:job-completion-await
                #:job-completion-error)
  (:import-from #:eikonal.harness.core.scope
                #:scope-of
                #:layer-empty-p
                #:make-anonymous-entries
                #:anonymous-entries-append
                #:anonymous-entries-values
                #:anonymous-entries-empty-p
                #:make-scoped-layers
                #:scoped-layers-global
                #:scoped-layers-chain-layers
                #:scoped-layers-effect)
  (:import-from #:eikonal.harness.native.config
                #:defconfig-view
                #:schema-const
                #:schema-default
                #:schema-max
                #:schema-min
                #:schema-number
                #:schema-step
                #:schema-union
                #:schema-validate
                #:validation-error)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session
                #:agent-id
                #:agent-ctx
                #:agent-registry-get)
  (:import-from #:eikonal.harness.native.session
                #:session-append)
  (:import-from #:eikonal.harness.util.timeout
                #:make-deadline
                #:deadline-signal
                #:deadline-dispose
                #:timeout-of
                #:abort-signal-aborted-p
                #:abort-signal-listen)
  (:export
   #:output-ring
   #:make-output-ring
   #:ring-append
   #:ring-trim
   #:ring-read-from
   #:utf8-tail
   #:output-ring-total
   #:output-ring-earliest
   #:output-ring-retained-bytes
   ;; the provider and its configuration
   #:local-job-registry
   #:make-local-job-registry
   #:local-job-registry-configuration
   #:local-job-registry-agents
   #:local-job-registry-warn
   #:+task-wait-timeout+
   #:+default-max-concurrent-jobs-per-owner+
   #:+max-safe-integer+
   #:+config-schema+
   #:validate-config
   #:resolve-configuration
   #:max-concurrent-jobs-per-owner
   #:id-mode-of
   #:next-job-id
   #:+id-modes+

   ;; the one internal fact a case pins: a live wait's retained resolvers
   #:local-job-registry-wait-resolver-count

   ;; failures
   #:jobs-local-error
   #:jobs-local-error-code
   #:unknown-job-error
   #:unknown-job-error-id
   #:job-foreign-access-error
   #:job-foreign-access-error-id
   #:empty-job-kind-error
   #:empty-job-label-error
   #:invalid-output-limit-error
   #:invalid-output-limit-error-value
   #:job-limit-error
   #:job-limit-error-limit
   #:no-job-controller-error
   #:missing-agent-registry-error
   #:stale-job-owner-error
   #:stale-job-owner-error-id
   #:invalid-wait-timeout-error
   #:invalid-wait-timeout-error-value
   #:wait-aborted-error))
