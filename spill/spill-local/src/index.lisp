;;;; index.lisp --- the local filesystem spill backend
;;;;
;;;; Port of @deepseek-ai/dsh-spill-local (src/index.ts).
;;;;
;;;; LOCAL-SPILL-STORE persists oversized text to a private, session-scoped file
;;;; and answers a path locator with local read and grep guidance.  After
;;;; activation it runs one best-effort sweep that reclaims spill files older than
;;;; the configured age.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The sweep is synchronous and runs inside the effect
;;;;     The original launches the sweep without awaiting it and yields an async
;;;;     disposer that awaits the same promise, so activation is not delayed while
;;;;     a fiber unload still reaches quiescence.  There is no promise here and
;;;;     nothing to await: the sweep runs to completion while the effect body
;;;;     runs, and the effect's disposer is NIL.  The guarantee that survives is
;;;;     the one that matters — no sweep I/O outlives the fiber — and the cost is
;;;;     that activation waits for the sweep instead of overlapping it.  The sweep
;;;;     is bounded by the entries under a few temp roots and happens once per
;;;;     process.
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `cleanupPeriodDays` is `:cleanup-period-days` here, which is how this
;;;;     port spells every multi-word key.
;;;;
;;;;   The two test seams are generic functions
;;;;     The original's protected `gatherRoots` and `defaultRootsBase` are
;;;;     overridden by test subclasses.  They are generic functions here, named
;;;;     for the class, so a test can write a method on either one instead of
;;;;     subclassing — which is also the only way to reach them, since a subclass
;;;;     inherits the service name and would register as the same service.
;;;;
;;;;   A sweep failure goes to the context logger
;;;;     `this.ctx.logger.warn(message)` becomes CORDIS:LOGGER-WARN on the
;;;;     service's own context logger, the same routing the original has.  The
;;;;     message is passed as an argument rather than as the control string, so a
;;;;     path holding a tilde cannot be read as format syntax.

(in-package #:eikonal.harness.spill.spill-local)

(defparameter +seconds-per-day+ (* 24 60 60)
  "Seconds in one day, which is how the config's days become a sweep cutoff.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :root (schemastery:schema-string)
         :cleanup-period-days (schemastery:schema-default
                               (schemastery:schema-natural) 30)))
  "The plugin's configuration shape.

`:ROOT` has no default on purpose.  A member with no default is dropped when its
key is absent, which is how the port tells an omitted root from an empty one.
Giving it a NIL default would instead fail every config that omits it, because
NIL is not a string.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(cordis:defservice local-spill-store (spill-store)
    ((root :initform nil :accessor local-spill-store-root)
     (cleanup-period-days :initform 0
                          :accessor local-spill-store-cleanup-period-days))
  :config #'validate-config
  :documentation
  "Local filesystem spill backend, registered as the `spill-store` service.

Files land under `<root>/session-<hash>/` with unpredictable names, an exclusive
owner-only (0600) write, and a private (0700) root, because a spilled tool result
must not be readable by other local users or redirectable through a planted
symlink.  The service name is the base class's; see EIKONAL.HARNESS.SPILL.SPILL.

After activation the service runs one best-effort sweep reclaiming files older
than the configured age.  The sweep belongs to the plugin fiber, so unloading the
fiber cannot leave sweep I/O behind.")

(defgeneric local-spill-store-gather-roots (store warn)
  (:documentation
   "The roots STORE's startup sweep covers, each flagged for prune-when-empty.

The discovered prior-default roots are pruned when emptied; the active root is
never itself pruned while this process may still write into it.  A test overrides
this to hand the sweep an isolated root set instead of scanning a real one."))

(defmethod local-spill-store-gather-roots ((store local-spill-store) warn)
  (gather-sweep-roots (local-spill-store-root store) warn
                      (local-spill-store-default-roots-base store)))

(defgeneric local-spill-store-default-roots-base (store)
  (:documentation
   "The directory STORE scans for prior default roots.

That is the OS temporary directory, where PRIVATE-ROOT creates them and the only
place they accumulate.  A test overrides this to point discovery at a fixture
rather than the real temporary directory."))

(defmethod local-spill-store-default-roots-base ((store local-spill-store))
  (declare (ignore store))
  (%trim-slashes (namestring (uiop:temporary-directory))))

(defmethod initialize-instance :after ((store local-spill-store) &key &allow-other-keys)
  "Resolve the configured root and register the startup sweep.

The root is fixed here rather than read per save, so a configuration change cannot
move files mid-session.  A sweep that would delete nothing is not registered at
all, which is what an age of zero means."
  (let* ((config (cordis:service-config store))
         (root (getf config :root))
         (days (or (getf config :cleanup-period-days) 0))
         (ctx (cordis:service-ctx store)))
    (setf (local-spill-store-root store)
          (if root (%absolute-path root) (private-root))
          (local-spill-store-cleanup-period-days store) days)
    (when (plusp days)
      (cordis:context-effect
       ctx
       (lambda ()
         (flet ((report (message)
                  (cordis:logger-warn (cordis:context-logger ctx) "~a" message)))
           (sweep-spill-roots (local-spill-store-gather-roots store #'report)
                              (- (unix-now) (* days +seconds-per-day+))
                              #'report))
         nil)
       "spill-local cleanup sweep"))))

(defmethod save-text ((store local-spill-store) input)
  "Persist INPUT's content under STORE's root and describe where it went.

The byte count is the content's UTF-8 length, and the hint names the two tools a
caller can use to read the file back."
  (multiple-value-bind (path bytes)
      (save-text-file (local-spill-store-root store)
                      (spill-owner-session-id (save-text-spill-owner input))
                      (save-text-spill-suggested-name input)
                      (save-text-spill-content input))
    (list :locator (spill-locator path)
          :bytes bytes
          :retrieval-hint "Use read with offset/limit, or grep this path to search within it.")))
