;;;; fiber.lisp --- plugin runtime instance, lifecycle, and effects
;;;;
;;;; Port of vendor/cordis/src/fiber.ts.
;;;;
;;;; The one structural difference from the original is how lifecycle
;;;; transitions are driven.  TypeScript spreads them across async methods
;;;; (`_reload`, `_unload`, `_setEpoch`) that hand control back through the
;;;; microtask queue, so the chain unload -> reload -> unload runs as an
;;;; iterative loop in the event loop.  There is no event loop here, so
;;;; FIBER-DRIVE performs that loop explicitly: it compares the requested epoch
;;;; against the realized load state and runs whichever transition is missing,
;;;; re-checking the epoch after every transition so reentrant invalidation
;;;; converges instead of recursing.  Which transition is missing is decided by
;;;; FIBER-NEXT-TRANSITION and carried out by FIBER-TRANSITION, a generic
;;;; function, so the two transitions are the only thing a fiber subclass has to
;;;; know about.

(in-package #:cordis)

(defclass fiber ()
  ((uid :initform nil :accessor fiber-uid)
   (parent :initarg :parent :accessor fiber-parent)
   (ctx :initform nil :accessor fiber-ctx)
   (raw-config :initarg :raw-config :initform nil :accessor fiber-raw-config)
   (config :initform nil :accessor fiber-config)
   (state :initform :pending :accessor fiber-state)
   (dispose-fn :initform nil :accessor fiber-dispose-fn)
   (store :initform nil :accessor fiber-store)
   (inertia :initform nil :accessor fiber-inertia)
   ;; Keyed by event key (a keyword), and the only event whose listeners a fiber
   ;; owns is `internal/update'; see EVENTS-LISP's EVENT-KEY.
   (hooks :initform (make-hash-table :test 'eq) :accessor fiber-hooks)
   (disposables :initform (make-disposable-list) :accessor fiber-disposables)
   (inject :initarg :inject :initform (make-hash-table :test 'equal)
           :accessor fiber-inject)
   (runtime :initarg :runtime :initform nil :accessor fiber-runtime)
   (error :initform nil :accessor fiber-error)
   (epoch :initform :inactive :accessor fiber-epoch)
   (impl-store :initform (make-hash-table :test 'equal) :accessor fiber-impl-store))
  (:documentation
   "Runtime instance of one plugin application.

A fiber tracks dependency state, validated config, lifecycle effects, and the
cleanup of the plugin context returned by CONTEXT-PLUGIN.  STATE is one of
:PENDING (waiting for required services), :LOADING (the plugin body is
running), :ACTIVE, :FAILED (the body or its config threw), :UNLOADING
(disposers are running), or :DISPOSED (UID was cleared).

The two subclasses below exist because how a fiber is initialized and whether it
has a plugin runtime are questions about what kind of fiber it is.  Asking them
with (NULL (FIBER-RUNTIME FIBER)) made the slot stand in for the type, so the
setup code had to branch before it could do anything, and the same question was
reasked in CONTEXT- and FIBER-RESOLVE-CONFIG."))

(defclass root-fiber (fiber)
  ()
  (:documentation
   "The fiber of the root context, owning the built-in services' own effects.

It is always active, has uid 0, and is never reloaded: its dispose function
restarts the context's services rather than unloading the fiber.  Since there is
no plugin, RUNTIME stays NIL and config validation is skipped."))

(defclass plugin-fiber (fiber)
  ()
  (:documentation
   "A fiber created by loading one plugin application.

Its RUNTIME is the record shared with every other fiber of the same plugin
callback; it carries the plugin's name, config validator, and entrypoint."))

;;; ---------------------------------------------------------------------------
;;; Construction
;;; ---------------------------------------------------------------------------

(defun make-plugin-fiber (parent config inject runtime)
  "Create a fiber under PARENT for the plugin application RUNTIME.

PARENT is the context the plugin was loaded from, CONFIG the raw config, INJECT
the resolved dependency map (service name -> intercept config or NIL), and
RUNTIME the record shared with the plugin's other fibers."
  (make-instance 'plugin-fiber :parent parent :raw-config config
                               :inject (or inject (make-hash-table :test 'equal))
                               :runtime runtime))

(defun make-root-fiber (ctx)
  "Create the root fiber of CTX.

The root fiber owns the built-in services' own effects and is always active."
  (make-instance 'root-fiber :parent ctx))

(defmethod initialize-instance :after ((fiber root-fiber) &key)
  (setup-root-fiber fiber))

(defmethod initialize-instance :after ((fiber plugin-fiber) &key)
  (setup-plugin-fiber fiber))

(defun fiber-dispose-root (fiber)
  "Make FIBER terminal: unload every child/effect, then clear its identity.

The root is not reloadable, so this is a real terminal transition rather than
FIBER-RESTART: after it, CONTEXT-EFFECT / CONTEXT-ON on the same context signal
INACTIVE-EFFECT, and a second dispose is a no-op.  The context object itself is
left allocated (callers may still hold it), but it owns nothing.
"
  (when (fiber-uid fiber)
    (fiber-unload fiber)
    (setf (fiber-uid fiber) nil
          (fiber-state fiber) :disposed
          (fiber-epoch fiber) :inactive))
  nil)

(defun setup-root-fiber (fiber)
  "Initialize FIBER as the root fiber of the context it was created for."
  (let ((ctx (fiber-parent fiber)))
    (setf (fiber-uid fiber) 0)
    (setf (fiber-ctx fiber) ctx)
    (setf (fiber-state fiber) :active)
    (setf (fiber-store fiber) (make-hash-table :test 'equal))
    (setf (fiber-epoch fiber) "")
    (setf (fiber-dispose-fn fiber) (lambda () (fiber-dispose-root fiber)))
    fiber))

(defun setup-plugin-fiber (fiber)
  "Initialize FIBER as a plugin fiber, under the context it was created for."
  (let ((parent (fiber-parent fiber))
        (runtime (fiber-runtime fiber)))
    (setf (fiber-uid fiber) (registry-next-uid (context-registry parent)))
    (let ((ctx (context-extend parent :fiber fiber)))
      (setf (fiber-ctx fiber) ctx)
      ;; Inject config becomes this fiber's intercept entries.
      (let ((entries (alexandria:hash-table-alist (fiber-inject fiber))))
        (when entries
          (let ((table (make-hash-table :test 'equal)))
            (dolist (entry entries)
              (unless (null (cdr entry))
                (setf (gethash (car entry) table) (cdr entry))))
            (setf (context-intercept-table ctx) table)))))

    ;; The fiber's dispose function is owned by the PARENT fiber, so unloading
    ;; the parent tears the child down; the child's own disposables hold only the
    ;; effects its plugin body registered.
    (setf (fiber-dispose-fn fiber)
          (fiber-effect (context-fiber parent)
            (lambda ()
              (let ((remove (dl-push (plugin-runtime-fibers runtime) fiber)))
                (lambda ()
                  (setf (fiber-uid fiber) nil)
                  ;; Notify teardown without letting one observer break ownership
                  ;; cleanup.
                  (publish-plugin-disposed fiber)
                  (when (registry-has (context-registry (fiber-ctx fiber))
                                      (plugin-runtime-callback runtime))
                    (funcall remove)
                    (when (zerop (dl-length (plugin-runtime-fibers runtime)))
                      (registry-delete (context-registry (fiber-ctx fiber))
                                       (plugin-runtime-callback runtime))))
                  (fiber-set-epoch fiber :inactive)
                  ;; The epoch drive unloads a fiber that was loaded, but a fiber
                  ;; that never loaded (PENDING) or one whose plugin threw already
                  ;; has an inactive epoch, so the drive is a no-op and whatever
                  ;; the fiber still owns — effects an internal/plugin observer
                  ;; registered, a store a failed load left — would leak with it.
                  (when (and (null (fiber-inertia fiber))
                             (or (fiber-store fiber)
                                 (plusp (dl-length (fiber-disposables fiber)))))
                    (fiber-unload fiber))
                  nil)))
            "ctx.plugin()"))

    ;; Publish only after the parent owns a fully assigned disposer: a
    ;; synchronous observer may dispose either this fiber or its parent.
    (handler-case
        (context-emit (fiber-ctx fiber) 'internal/plugin fiber)
      (error (condition)
        (fiber-dispose fiber)
        (error condition)))

    ;; Keep the initial notification's historical PENDING view.  The observer may
    ;; also extend `inject`, so resolve dependencies only after publication.
    (when (and (fiber-uid fiber)
               (not (eq (fiber-state (context-fiber parent)) :unloading)))
      (dolist (name (alexandria:hash-table-keys (fiber-inject fiber)))
        (fiber-check-impl fiber name))
      (fiber-refresh fiber))
    fiber))

(defun publish-plugin-disposed (fiber)
  "Dispatch `internal/plugin` for a fiber being torn down.

Each listener runs in isolation: a failing observer must not break the
ownership cleanup that is unwinding."
  (let ((ctx (fiber-ctx fiber)))
    (dolist (callback (events-dispatch (context-events ctx) :emit
                                       'internal/plugin (list fiber) ctx))
      (handler-case (funcall callback fiber)
        (error (condition) (context-log-error ctx condition))))))

;;; ---------------------------------------------------------------------------
;;; State
;;; ---------------------------------------------------------------------------

(defun fiber-assert-active (fiber)
  "Signal INACTIVE-EFFECT-ERROR when FIBER has already been disposed."
  (unless (fiber-uid fiber)
    (inactive-effect))
  t)

(defun fiber-get-state (fiber)
  "Derive FIBER's lifecycle state from its uid, error, and epoch."
  (cond ((null (fiber-uid fiber)) :disposed)
        ((fiber-error fiber) :failed)
        ((not (eq (fiber-epoch fiber) :inactive)) :active)
        (t :pending)))

(defun fiber-update-state (fiber compute)
  "Assign FIBER's state from COMPUTE (falling back to FIBER-GET-STATE).

Emits `internal/status` on change and, when the change crosses the ACTIVE
boundary, re-notifies every service this fiber provides."
  (let ((old (fiber-state fiber)))
    (setf (fiber-state fiber) (or (funcall compute) (fiber-get-state fiber)))
    (when (eq old (fiber-state fiber))
      (return-from fiber-update-state (fiber-state fiber)))
    (context-emit (fiber-ctx fiber) 'internal/status fiber old)
    (when (or (eq old :active) (eq (fiber-state fiber) :active))
      (let* ((ctx (fiber-ctx fiber))
             (reflect (context-reflect ctx)))
        (loop for key being the hash-keys of (reflect-store reflect)
                using (hash-value impl)
              when (eq (impl-fiber impl) fiber)
                do (reflect-notify reflect ctx (list (impl-name impl)))))))
  (fiber-state fiber))

(defun fiber-name (fiber)
  "Display name of FIBER: the nearest named ancestor runtime, else \"root\"."
  (loop
    (let ((runtime (fiber-runtime fiber)))
      (when (and runtime (plugin-runtime-name runtime))
        (return (plugin-runtime-name runtime))))
    (let ((parent-fiber (context-fiber (fiber-parent fiber))))
      (when (eq parent-fiber fiber)
        (return "root"))
      (setf fiber parent-fiber))))

;;; ---------------------------------------------------------------------------
;;; Effects
;;; ---------------------------------------------------------------------------

(defun fiber-effect (fiber execute &optional (label "anonymous"))
  "Register a cleanup-aware effect on FIBER.

EXECUTE runs immediately; the disposers it produces are collected and run in
reverse order either when the returned disposer is called or when the fiber
unloads, whichever comes first.  Calling the disposer twice is a no-op.

Signals INACTIVE-EFFECT-ERROR when FIBER is disposed or unloading, and
INVALID-EFFECT-ERROR when EXECUTE returns an unsupported shape.

LABEL appears in FIBER-GET-EFFECTS diagnostics."
  (fiber-assert-active fiber)
  (when (eq (fiber-state fiber) :unloading)
    (inactive-effect))
  (let ((disposables '())
        (live t)
        (meta (make-effect-meta :label label))
        (wrapper nil))
    (labels ((drain ()
               (let ((pending disposables))
                 (setf disposables '())
                 (dolist (disposable pending)
                   (funcall disposable))))
             (collect (disposable)
               (push disposable disposables)
               ;; A collected disposer may itself be a registered effect
               ;; wrapper; it must not also run as the fiber's own disposable.
               (dl-delete (fiber-disposables fiber) disposable)
               (let ((child (gethash disposable *effect-meta*)))
                 (when child
                   (push child (effect-meta-children meta))))))
      (setf wrapper
            (lambda ()
              (when live
                (setf live nil)
                (remhash wrapper *effect-meta*)
                (drain))))
      (setf (gethash wrapper *effect-meta*) meta)
      ;; Make the effect visible to a reentrant owner unload before EXECUTE
      ;; runs any plugin code.
      (let ((remove (dl-push (fiber-disposables fiber) wrapper)))
        (handler-case
            (progn
              (dolist (disposable (normalize-effect (funcall execute)))
                (collect disposable))
              (unless live
                ;; The owner unloaded while EXECUTE ran.  Whatever was
                ;; collected after that reentrant drain must still be released.
                (drain)
                (funcall remove)))
          (error (condition)
            (setf live nil)
            (remhash wrapper *effect-meta*)
            (drain)
            (funcall remove)
            (error condition))))
      wrapper)))

(defun fiber-get-effects (fiber)
  "Diagnostics metadata for FIBER's currently registered effects."
  (let ((result '()))
    (dolist (disposable (dl-values (fiber-disposables fiber)) (nreverse result))
      (let ((meta (gethash disposable *effect-meta*)))
        (when meta (push meta result))))))

;;; ---------------------------------------------------------------------------
;;; Dependency tracking
;;; ---------------------------------------------------------------------------

(defun fiber-check-impl (fiber name)
  "Refresh FIBER's cached implementation record for service NAME.

The record is dropped when the implementation is missing, inactive, or fails
its availability predicate.  CTX is passed to that predicate because the original
calls it with `this` rebound to the reading context, which is what a service
resolves its own intercept config against."
  (let* ((ctx (fiber-ctx fiber))
         (impl (reflect-get-impl (context-reflect ctx) ctx name :strict t)))
    (cond
      ((null impl) (remhash name (fiber-impl-store fiber)))
      ((null (impl-check impl))
       (setf (gethash name (fiber-impl-store fiber)) impl))
      (t
       (handler-case
           (if (funcall (impl-check impl) ctx)
               (setf (gethash name (fiber-impl-store fiber)) impl)
               (remhash name (fiber-impl-store fiber)))
         (error (condition)
           (context-log-error (fiber-ctx (impl-fiber impl)) condition)
           (remhash name (fiber-impl-store fiber))))))))

(defun fiber-refresh (fiber)
  "Recompute FIBER's epoch from its cached implementations and apply it.

The epoch is :INACTIVE while any required service is unavailable, otherwise a
string of the providing fibers' uids, so any change of provider reloads the
plugin."
  (let ((epoch ""))
    (dolist (name (alexandria:hash-table-keys (fiber-inject fiber)))
      (let ((impl (gethash name (fiber-impl-store fiber))))
        (if impl
            (setf epoch (concatenate 'string epoch ":"
                                     (princ-to-string (fiber-uid (impl-fiber impl)))))
            (progn
              (setf epoch :inactive)
              (return)))))
    (fiber-set-epoch fiber epoch)))

;;; ---------------------------------------------------------------------------
;;; Transitions
;;; ---------------------------------------------------------------------------

(defun fiber-set-epoch (fiber epoch)
  "Request EPOCH for FIBER and drive the transitions it implies.

While a transition is already running, only the epoch is recorded: the running
FIBER-DRIVE re-reads it after each step, which is how reentrant invalidation
converges."
  (let ((old (fiber-epoch fiber)))
    (when (equal epoch old)
      (return-from fiber-set-epoch nil))
    (setf (fiber-epoch fiber) epoch)
    (when (fiber-inertia fiber)
      (return-from fiber-set-epoch nil))
    (fiber-drive fiber)))

(defun fiber-next-transition (fiber)
  "The transition FIBER still owes, or NIL when it owes none.

The epoch says whether the plugin *wants* to be loaded and FIBER-STORE says
whether it *is* loaded, so those two together name a missing transition.

A transition that was *interrupted* is not visible in that pair.  An
`internal/status` observer runs outside any handler-case, so it can throw out of
the dispatch at the head of a transition, and the fiber is then left with
FIBER-STATE naming the transition that was cut short while the epoch and the
store already agree.  That state is checked first, and only from the outermost
drive: inside a running transition the same state simply means the transition is
still in flight.  Resuming finishes what was started, which is what makes the
store and the effect list consistent again.  A resumed load whose epoch has
since gone inactive is followed by an unload in the next iteration, the same way
any other load is.

The derived lifecycle state cannot name a *missing* transition.  A fiber whose
plugin threw is :FAILED while its store is already populated, and it still has
to unload; what is missing depends on the store, not on what the state is
called."
  (let ((want-active (not (eq (fiber-epoch fiber) :inactive)))
        (state (fiber-state fiber))
        (inertia (fiber-inertia fiber)))
    (cond ((and (null inertia) (eq state :loading)) :loading)
          ((and (null inertia) (eq state :unloading)) :unloading)
          ((and want-active (null (fiber-store fiber))) :loading)
          ((and (not want-active) (fiber-store fiber)) :unloading)
          (t nil))))

(defgeneric fiber-transition (fiber towards)
  (:documentation
   "Perform FIBER's missing lifecycle transition, named by TOWARDS.

TOWARDS is :LOADING or :UNLOADING, the value FIBER-INERTIA carries while the
transition runs.  A generic function rather than two calls in the driver, so a
fiber subclass can specialize how it loads or unloads without reimplementing
the driver loop."))

(defmethod fiber-transition ((fiber fiber) (towards (eql :loading)))
  (fiber-reload fiber))

(defmethod fiber-transition ((fiber fiber) (towards (eql :unloading)))
  (fiber-unload fiber))

(defun fiber-drive (fiber)
  "Run FIBER's lifecycle transitions until its load state matches its epoch.

Each iteration performs the transition FIBER-NEXT-TRANSITION names and re-reads
the epoch, because a disposer or observer may have changed it.

FIBER-INERTIA is held for the duration so that a reentrant FIBER-SET-EPOCH
records its epoch instead of driving it.  The unwind-protect releases it even
when a transition signals: an observer can throw out of an `internal/status`
dispatch, and a fiber left looking in-flight would then never be driven again."
  (unwind-protect
       (loop for towards = (fiber-next-transition fiber)
             while towards
             do (setf (fiber-inertia fiber) towards)
                (fiber-transition fiber towards))
    (setf (fiber-inertia fiber) nil))
  (fiber-error fiber))

(defun fiber-resolve-config (fiber config)
  "Run CONFIG through the `internal/config` waterfall and the plugin's validator."
  (let ((*updating-fiber* fiber))
    (setf config (context-waterfall (fiber-ctx fiber) 'internal/config config
                                    (lambda (config next)
                                      (declare (ignore next))
                                      config))))
  ;; A root fiber runs no plugin, so it declares no validator to run.
  (if (typep fiber 'plugin-fiber)
      (resolve-config (fiber-runtime fiber) config)
      config))

(defun fiber-execute-runtime (fiber)
  "Run FIBER's plugin entrypoint.

The runtime's INVOKE closure carries the shape difference: a class plugin
constructs an instance with :CTX and :CONFIG, an object plugin calls
PLUGIN-APPLY, and a function plugin is called with (ctx config)."
  (let ((runtime (fiber-runtime fiber)))
    (when runtime
      (funcall (plugin-runtime-invoke runtime)
               (fiber-ctx fiber)
               (fiber-config fiber)))))

(defun fiber-reload (fiber)
  "Bring FIBER into the active state.

The original re-checks the epoch between the config resolution and the runtime
call because those are `await' points.  Here the whole body runs without an
interruption point that could invalidate the epoch, so the check this port used
to carry was always true; the epoch is still re-read by FIBER-DRIVE around the
transition."
  (fiber-update-state fiber (lambda () :loading))
  (setf (fiber-store fiber) (alexandria:copy-hash-table (fiber-impl-store fiber)))
  (handler-case
      (progn
        (setf (fiber-config fiber)
              (fiber-resolve-config fiber (fiber-raw-config fiber)))
        (fiber-execute-runtime fiber)
        (setf (fiber-error fiber) nil))
    (error (condition)
      (context-log-error (fiber-ctx fiber) condition)
      (setf (fiber-error fiber) condition)
      (setf (fiber-epoch fiber) :inactive)))
  (fiber-update-state fiber (constantly nil))
  (fiber-store fiber))

(defun fiber-unload (fiber)
  "Tear FIBER down, running its class plugins' disposers in reverse order."
  (fiber-update-state fiber (lambda () :unloading))
  (dolist (disposable (dl-clear (fiber-disposables fiber)))
    (handler-case (funcall disposable)
      (error (condition) (context-log-error (fiber-ctx fiber) condition))))
  (setf (fiber-store fiber) nil)
  (fiber-update-state fiber (constantly nil))
  (fiber-store fiber))

;;; ---------------------------------------------------------------------------
;;; Public lifecycle operations
;;; ---------------------------------------------------------------------------

(defun fiber-await (fiber)
  "Settle FIBER into a stable state, rethrowing any startup error."
  (fiber-drive fiber)
  (when (fiber-error fiber)
    (error (fiber-error fiber)))
  fiber)

(defun fiber-restart (fiber)
  "Dispose and immediately reload FIBER with its current config."
  (fiber-assert-active fiber)
  (fiber-set-epoch fiber :inactive)
  (fiber-refresh fiber)
  (fiber-await fiber))

(defun fiber-update (fiber config &optional no-save)
  "Validate and apply CONFIG, then restart FIBER.

The `internal/update` waterfall runs first, so update hooks can veto or replace
the restart by not calling `next`."
  (fiber-assert-active fiber)
  (setf (fiber-raw-config fiber) config)
  (unless (eq (fiber-state fiber) :active)
    ;; Config resolution may read injected services, so defer it until the
    ;; fiber can activate.
    (setf (fiber-error fiber) nil)
    (fiber-set-epoch fiber :inactive)
    (fiber-refresh fiber)
    (return-from fiber-update nil))
  (setf config (fiber-resolve-config fiber config))
  (let ((*updating-fiber* fiber))
    (context-waterfall (fiber-ctx fiber) 'internal/update config no-save
                       (lambda (config no-save next)
                         (declare (ignore no-save next))
                         (setf (fiber-config fiber) config)
                         (setf (fiber-error fiber) nil)
                         (fiber-restart fiber))))
  nil)

(defun fiber-dispose (fiber)
  "Unload FIBER and settle it into the disposed state."
  (funcall (fiber-dispose-fn fiber)))

;;; ---------------------------------------------------------------------------
;;; Printing
;;; ---------------------------------------------------------------------------

(defun fiber-state-name (fiber)
  "Lower-case name of FIBER's lifecycle state, for printing."
  (string-downcase (symbol-name (fiber-state fiber))))

(defmethod print-object ((fiber fiber) stream)
  "Print FIBER as its lifecycle state, uid, and plugin name.

The name comes from the fiber's own runtime rather than from FIBER-NAME, because
PRINT-OBJECT has to succeed on a fiber that is still being wired up, and
FIBER-NAME walks a parent chain that may not be filled in yet.  Every slot read
here has an initform, so none of them can be unbound."
  (print-unreadable-object (fiber stream :type t :identity t)
    (format stream "~a~@[ #~a~]~@[ ~a~]"
            (if (fiber-uid fiber) (fiber-state-name fiber) "disposed")
            (fiber-uid fiber)
            (if (typep fiber 'plugin-fiber)
                (plugin-runtime-name (fiber-runtime fiber))
                "root"))))

(defmethod describe-object ((fiber fiber) stream)
  "Describe FIBER's state, identity, parent, plugin, and last error."
  (format stream "~&~a~%  state: ~a~%  uid: ~a~%  plugin: ~a~%"
          fiber
          (fiber-state-name fiber)
          (fiber-uid fiber)
          (if (typep fiber 'plugin-fiber)
              (plugin-runtime-name (fiber-runtime fiber))
              "root"))
  (format stream "  parent: ~a~%  error: ~a~%"
          (or (fiber-parent fiber) "(none)")
          (or (fiber-error fiber) "(none)")))
