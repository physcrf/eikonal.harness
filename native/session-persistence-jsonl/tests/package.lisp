;;;; package.lisp --- test package for phase A of the JSONL backend port

(defpackage #:eikonal.harness.native.session-persistence-jsonl/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session-persistence-jsonl)
  (:import-from #:eikonal.harness.native.host
                #:define-hosted-service
                #:host-service)
  (:import-from #:eikonal.harness.native.session-persistence-jsonl
                ;; A non-exported constant the ported boundary cases compare against.
                #:+max-safe-integer+)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:+known-session-event-types+
                #:session-log-offset)
  (:import-from #:eikonal.harness.session.session-format-catalog
                #:+session-format-catalog+)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-parse
                #:json-stringify
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.redaction
                #:+redacted-text+
                #:*redaction-secret-values*)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+
                #:session-handle-read
                #:session-handle-append
                #:session-handle-flush
                #:session-handle-close
                #:session-handle-id
                #:session-handle-access
                #:session-handle-header
                #:session-handle-inherited-event-count
                #:session-handle-read-result-event-state
                #:session-handle-read-result-events
                #:session-persistence
                #:session-persistence-create
                #:session-persistence-open
                #:session-persistence-flush
                #:session-persistence-stat
                #:session-persistence-list
                #:session-persistence-not-found-error
                #:session-already-exists-error
                #:session-already-owned-error
                #:session-read-only-error
                #:session-handle-closed-error
                #:session-persistence-corruption-error
                #:session-format-unsupported-error
                #:session-format-version-refusal)
  (:export #:run-tests))
