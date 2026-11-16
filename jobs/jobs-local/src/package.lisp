;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  Everything this module consumes from another seam is imported
;;;; rather than reached through a package prefix — the reading the rest of this
;;;; checkout settled on: this is a consumer of those vocabularies and not an
;;;; extension of them.
;;;;
;;;; The jobs seam lends the service it implements and the vocabulary it reads, the
;;;; scope layer store the owner-relative tables, the agent registry the live owner
;;;; a job belongs to, and the timeout package the bounded wait and its
;;;; cancellation.

(defpackage #:eikonal.harness.jobs.jobs-local
  (:use #:cl)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid
                #:string-to-octets)
  (:import-from #:eikonal.harness.jobs.jobs
                #:+jobs-service-name+
                #:job-registry
                #:job-registry-start
                #:job-registry-update-progress
                #:job-registry-list
                #:job-registry-get
                #:job-registry-read
                #:job-registry-peek-output
                #:job-registry-claim-peeked-output
                #:job-registry-kill
                #:job-registry-wait
                #:job-registry-on-job-done
                #:job-registry-on-jobs-changed
                #:job-registry-attach-controller
                #:+terminal-job-statuses+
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
  (:import-from #:eikonal.harness.settings.config
                #:defconfig)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-registry-get)
  (:import-from #:eikonal.harness.core.session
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
   #:+task-wait-timeout+
   #:+default-max-concurrent-jobs-per-owner+
   #:+max-safe-integer+
   #:+config-schema+
   #:validate-config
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
