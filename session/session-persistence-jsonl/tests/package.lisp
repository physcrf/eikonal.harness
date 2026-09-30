;;;; package.lisp --- test package for phase A of the JSONL backend port

(defpackage #:dsh.session.session-persistence-jsonl/tests
  (:use #:cl #:fiveam #:dsh.session.session-persistence-jsonl)
  (:import-from #:dsh.session.session-persistence-jsonl
                ;; A non-exported constant the ported boundary cases compare against.
                #:+max-safe-integer+)
  (:import-from #:dsh.core.session
                #:+session-format-version+
                #:session-log-offset)
  (:import-from #:dsh.session.session-format-catalog
                #:+session-format-catalog+)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-parse
                #:json-stringify
                #:json-object-field)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.session.session-persistence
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