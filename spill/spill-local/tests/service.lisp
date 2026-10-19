;;;; service.lisp --- the backend as a cordis service
;;;;
;;;; The original's specs load `LocalSpillStore` on a fresh context and read the
;;;; service back through `ctx.spillStore`, then check root resolution, the save
;;;; result, config rejection, and the two test seams.  Everything here goes
;;;; through the plugin, never around it.

(in-package #:eikonal.harness.spill.spill-local/tests)

(in-suite spill-local-suite)

(test the-service-registers-as-spill-store-and-saves-under-the-configured-root
  "The backend is reachable under the base class's service name, its fiber is
active, and a save lands in the session directory with the byte count and the
retrieval hint a caller is promised."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (ctx store fiber) (load-store root :cleanup-period-days 0)
      (declare (ignore ctx))
      (is (typep store 'local-spill-store))
      (is (eq :active (cordis:fiber-state fiber)))
      (let ((ref (save-text store (request))))
        (is (string= (session-dir root "sess-1")
                     (parent (spill-ref-locator ref))))
        (is (string= "the full body" (read-file (spill-ref-locator ref))))
        (is (= 13 (spill-ref-bytes ref)))
        (is (string= "Use read with offset/limit, or grep this path to search within it."
                     (spill-ref-retrieval-hint ref)))))))

(test the-service-resolves-a-relative-configured-root-to-absolute
  "A configured root is resolved against the working directory and fixed at
construction, so a later working-directory change cannot move files mid-session."
  (multiple-value-bind (ctx store fiber) (load-store "." :cleanup-period-days 0)
    (declare (ignore ctx fiber))
    (is (char= #\/ (char (local-spill-store-root store) 0)))))

(test the-service-falls-back-to-the-private-root-when-none-is-configured
  (multiple-value-bind (ctx store fiber) (load-store nil :cleanup-period-days 0)
    (declare (ignore ctx fiber))
    (is (string= (private-root) (local-spill-store-root store)))))

(test the-service-signals-when-the-root-is-not-writable
  "A root that is a file rather than a directory makes the session-directory mkdir
fail, which is a real storage failure and must reach the caller rather than be
swallowed."
  (let* ((root (make-scratch-dir))
         (file (write-file (join root "not-a-dir") "x")))
    (multiple-value-bind (ctx store fiber) (load-store file :cleanup-period-days 0)
      (declare (ignore ctx fiber))
      (signals error (save-text store (request))))))

(test the-service-rejects-a-negative-or-fractional-cleanup-period-days
  "The config schema is a natural number, so a negative and a fractional age are
both rejected before the instance is constructed.  Cordis records the rejection on
the fiber rather than signalling out of the load."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (ctx fiber) (load-fiber root :cleanup-period-days -1)
      (declare (ignore ctx))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (typep (cordis:fiber-error fiber) 'error)))
    (multiple-value-bind (ctx fiber) (load-fiber root :cleanup-period-days 1.5)
      (declare (ignore ctx))
      (is (eq :failed (cordis:fiber-state fiber))))))

(test the-service-defaults-cleanup-period-days-to-30
  "The schema supplies the default before the instance is built, so an omitted key
reaches the service as 30.  Discovery is seamed at an empty base so the default
sweep cannot touch the real temporary directory."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (ctx store fiber)
        (load-store root :cleanup-period-days :absent :plugin 'discovering-store)
      (declare (ignore ctx))
      (is (= 30 (local-spill-store-cleanup-period-days store)))
      (cordis:fiber-dispose fiber))))

(test the-service-default-discovery-base-is-the-os-tmpdir
  "Every other sweep test seams the base, so pin the production default here: the
OS temporary directory, where the private roots accumulate."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (ctx store fiber)
        (load-store root :plugin 'swept-store :cleanup-period-days 30 :roots '())
      (declare (ignore ctx))
      (is (string= (strip-slashes (namestring (uiop:temporary-directory)))
                   (local-spill-store-default-roots-base store)))
      (cordis:fiber-dispose fiber))))

(test the-service-routes-a-sweep-failure-to-the-context-logger
  "The sweep reports through the service's own context logger, so the failure is
observable as a WARN-level log message and the load still settles cleanly."
  (let ((*warnings* '()))
    (let* ((root (make-scratch-dir))
           (file (write-file (join root "not-a-dir") "x"))
           (ctx (cordis:make-context)))
      (capture-logger-warnings ctx)
      (multiple-value-bind (loaded store fiber)
          (load-store file :plugin 'swept-store :cleanup-period-days 30
                           :roots (list (active file)) :ctx ctx)
        (declare (ignore loaded store))
        (is (warned-about-p "skipped unsafe root"))
        (cordis:fiber-dispose fiber)))))
