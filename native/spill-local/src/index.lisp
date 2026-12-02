;;;; index.lisp --- the local filesystem spill backend as a native service
;;;;
;;;; Port of @deepseek-ai/dsh-spill-local (src/index.ts).
;;;;
;;;; LOCAL-SPILL-STORE persists oversized text to a private, session-scoped file
;;;; and answers a path locator with local read and grep guidance.  After
;;;; activation it runs one best-effort sweep that reclaims spill files older than
;;;; the configured age.
;;;;
;;;; Four differences from the original, plus the migration's service shape:
;;;;
;;;;   The sweep is synchronous and runs inside ACTIVATE
;;;;     The original launches the sweep without awaiting it and yields an async
;;;;     disposer that awaits the same promise, so activation is not delayed while
;;;;     a fiber unload still reaches quiescence.  There is no promise here and
;;;;     nothing to await: the sweep runs to completion before ACTIVATE answers,
;;;;     and the service keeps an empty disposer stack because the sweep owns no
;;;;     I/O to cancel.  The guarantee that survives is the one that matters — no
;;;;     sweep I/O outlives the service — and the cost is that activation waits
;;;;     for the sweep instead of overlapping it.  The sweep is bounded by the
;;;;     entries under a few temp roots and happens once per process.
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `cleanupPeriodDays` is `:cleanup-period-days` here, which is how this
;;;;     port spells every multi-word key.
;;;;
;;;;   The two test seams are generic functions
;;;;     The original's protected `gatherRoots' and `defaultRootsBase` are
;;;;     overridden by test subclasses.  They are generic functions here, named
;;;;     for the class, so a test can write a method on either one instead of
;;;;     subclassing — which is also the only way to reach them with the cordis
;;;;     plugin, since a subclass inherits the service name and would register as
;;;;     the same service.  The native class can be subclassed freely, but the
;;;;     methods are kept because consumers and suites already spell this seam.
;;;;
;;;;   A sweep failure goes to the host's warning sink
;;;;     `this.ctx.logger.warn(message)` becomes a WARN constructor argument: a
;;;;     function of `(CONTROL &REST ARGUMENTS)` the composition may point at
;;;;     `cordis:logger-warn` on the host's logger.  The message is passed as an
;;;;     argument rather than as the control string, so a path holding a tilde
;;;;     cannot be read as format syntax.
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice local-spill-store (spill-store)' with `:config'
;;;;     becomes LOCAL-SPILL-STORE, a plain EIKONAL.HARNESS.NATIVE.SERVICE
;;;;     service (NOT a `cordis:service`, and not a subclass of the seam's
;;;;     abstract SPILL-STORE class).  The row's configuration and the host's
;;;;     warning sink are constructor arguments, and the store implements the
;;;;     seam's SAVE-TEXT generic directly, so `cordis:context-get' appears
;;;;     nowhere.  ACTIVATE resolves the configuration, fixes the root, runs the
;;;;     startup sweep, and stores the disposer stack; DEACTIVATE runs it in
;;;;     reverse.
;;;;
;;;; The seam's service key is published by the composition, not by this module:
;;;; the tree row maps this native service name to
;;;; `eikonal.harness.native.spill:spill-store' through the compat adapter's
;;;; `:provide' alist.

(in-package #:eikonal.harness.native.spill-local)

(defparameter +seconds-per-day+ (* 24 60 60)
  "Seconds in one day, which is how the config's days become a sweep cutoff.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :root (schemastery:schema-string)
         :cleanup-period-days (schemastery:schema-default
                               (schemastery:schema-natural) 30)))
  "The service's configuration shape.

`:ROOT` has no default on purpose.  A member with no default is dropped when its
key is absent, which is how the port tells an omitted root from an empty one.
Giving it a NIL default would instead fail every config that omits it, because
NIL is not a string.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-configuration (configuration)
  "Validate CONFIGURATION and answer its resolved plist.

The plugin's `CONFIG' validator ran before activation; here ACTIVATE runs the
same schema before a root is fixed or a sweep can run, so a row with an unusable
age is refused rather than leaving a half-initialized store."
  (multiple-value-bind (resolved issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    resolved))

(defun %default-warn (control &rest arguments)
  "Report a sweep failure to `*ERROR-OUTPUT*' when no host sink was supplied.

The composition normally passes `cordis:logger-warn' over the host's logger; a
programmatic construction with no sink still leaves the failure observable
instead of discarding it."
  (apply #'format *error-output* control arguments)
  (values))

(define-service local-spill-store
    (:documentation
     "Local filesystem spill backend, the native implementation of the
`spill-store' seam.

Files land under `<root>/session-<hash>/` with unpredictable names, an exclusive
owner-only (0600) write, and a private (0700) root, because a spilled tool result
must not be readable by other local users or redirectable through a planted
symlink.

CONFIGURATION is the row's own configuration plist: `:ROOT' is the storage root
(an omitted root takes PRIVATE-ROOT, the process-private temporary directory),
and `:CLEANUP-PERIOD-DAYS' is the startup sweep's age in days, defaulted to 30
and disabled by zero.  WARN is the host's warning sink, a function of
`(CONTROL &REST ARGUMENTS)`, which the sweep's contained failures report through.

ACTIVATE resolves the configuration, fixes the root for the lifetime of the
instance, and runs one best-effort sweep reclaiming spill files older than the
configured age; the sweep is synchronous, so it owns no disposer and the stack
stays empty.  DEACTIVATE runs whatever that stack holds in reverse, which is the
contract a future asynchronous or timer-driven sweep would satisfy.")
  ((configuration :initarg :configuration :initform nil
                  :reader local-spill-store-configuration)
   (warn :initarg :warn :initform #'%default-warn
         :reader local-spill-store-warn)
   (root :initform nil :accessor local-spill-store-root)
   (cleanup-period-days :initform 0
                        :accessor local-spill-store-cleanup-period-days)
   (disposers :initform '() :accessor local-spill-store-disposers)))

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

(defmethod activate ((store local-spill-store))
  "Resolve the configuration, fix the root, and run the startup sweep.

The root is fixed here rather than read per save, so a configuration change cannot
move files mid-session.  A sweep that would delete nothing is not run at all,
which is what an age of zero means.  The sweep is synchronous: it has finished by
the time this method answers, so there is no cleanup handle to keep and the
disposer stack is empty."
  (let* ((resolved (resolve-configuration (local-spill-store-configuration store)))
         (root (getf resolved :root))
         (days (or (getf resolved :cleanup-period-days) 0)))
    (setf (local-spill-store-root store)
          (if root (%absolute-path root) (private-root))
          (local-spill-store-cleanup-period-days store) days
          (local-spill-store-disposers store) '())
    (when (plusp days)
      (let ((report (let ((sink (local-spill-store-warn store)))
                      (lambda (message)
                        (funcall sink "~a" message)))))
        (sweep-spill-roots (local-spill-store-gather-roots store report)
                           (- (unix-now) (* days +seconds-per-day+))
                           report)))
    store))

(defmethod deactivate ((store local-spill-store))
  "Run every disposer ACTIVATE stored, in reverse order.

The startup sweep is synchronous, so the stack is empty today; running it in
reverse is still the contract, and it keeps a future registration honest."
  (dolist (dispose (reverse (local-spill-store-disposers store)))
    (funcall dispose))
  (setf (local-spill-store-disposers store) '())
  (values))

(defmethod save-text ((store local-spill-store) input)
  "Persist INPUT's content under STORE's root and describe where it went.

The byte count is the content's UTF-8 length, and the hint names the two tools a
caller can use to read the file back.  Implementing this generic is how the store
registers under the spill seam; consumers resolve the instance by the seam's
service key and call SAVE-TEXT exactly as before."
  (multiple-value-bind (path bytes)
      (save-text-file (local-spill-store-root store)
                      (spill-owner-session-id (save-text-spill-owner input))
                      (save-text-spill-suggested-name input)
                      (save-text-spill-content input))
    (list :locator (spill-locator path)
          :bytes bytes
          :retrieval-hint "Use read with offset/limit, or grep this path to search within it.")))
