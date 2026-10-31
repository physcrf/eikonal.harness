;;;; composition.lisp --- the Schedule tools over a live host runtime
;;;;
;;;; One entry point a deployment calls: open the task store, install the
;;;; delivery runtime, register the four tools, and add the shared authorization
;;;; section.  Keeping the wiring here means a composition does not have to know
;;;; which store or runtime implementation is behind it.

(in-package #:eikonal.harness.schedule.tool-schedule)

(defun register-schedule-composition (ctx &key store directory (interval-ms 1000) (start t))
  "Install the Schedule runtime and tools on CTX.

STORE, or a file store under DIRECTORY, holds the tasks; the runtime is started
unless START is NIL.  Answers `(VALUES RUNTIME STORE)' so a test or a caller can
stop the runtime or read the tasks."
  (let* ((runtime
           (eikonal.harness.schedule.schedule-runtime:install-schedule-runtime
            ctx :store store :directory directory :interval-ms interval-ms))
         (store (eikonal.harness.schedule.schedule-runtime:host-schedule-runtime-store
                 runtime)))
    (register-host-schedule-tools ctx store)
    (register-schedule-guidance ctx)
    (when start
      (eikonal.harness.schedule.schedule-runtime:schedule-runtime-start runtime))
    (values runtime store)))
