;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; runtime half is `src/index.ts'.  The native service protocol is USEd because
;;;; SCHEDULE-RUNTIME-SERVICE is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; The Schedule domain vocabulary, the Session store, the Session id, and the
;;;; user-message constructor are imported rather than used, the way the sibling
;;;; native modules import a neighbour they consume: this system is the host-wide
;;;; delivery loop, not an extension of the domain or the Session seam.

(defpackage #:eikonal.harness.native.schedule-runtime
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.schedule
                #:schedule-store-list
                #:schedule-store-get
                #:schedule-store-put
                #:schedule-store-delete
                #:make-memory-schedule-store
                #:make-file-schedule-store
                #:parse-offset-instant
                #:format-offset-instant
                #:parse-rrule
                #:rrule-next-occurrence
                #:resolve-recurring-occurrence
                #:schedule-log-error)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-store-get
                #:session-store-create
                #:session-append
                #:session-id)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:export #:host-schedule-runtime
           #:host-schedule-runtime-store
           #:make-host-schedule-runtime
           #:schedule-runtime-service
           #:make-schedule-runtime-service
           #:schedule-runtime-service-context
           #:schedule-runtime-service-sessions
           #:schedule-runtime-service-store
           #:schedule-runtime-service-directory
           #:schedule-runtime-service-interval-ms
           #:schedule-runtime-service-runtime
           #:schedule-runtime-service-disposers
           #:schedule-runtime-service-start
           #:schedule-runtime-service-stop
           #:schedule-runtime-start
           #:schedule-runtime-stop
           #:schedule-runtime-tick
           #:schedule-runtime-due-tasks
           #:schedule-runtime-deliver
           #:schedule-runtime-next-target
           #:schedule-runtime-error
           #:schedule-runtime-error-message
           #:schedule-runtime-tick-failed
           #:schedule-runtime-tick-failed-cause))
