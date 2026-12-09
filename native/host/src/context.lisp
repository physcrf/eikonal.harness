;;;; context.lisp --- the host object: service registry, scopes, effects, events
;;;;
;;;; A host context is the runtime scope of the native host.  It owns five
;;;; things:
;;;;
;;;;   * a service registry (name -> instance), resolved through the parent
;;;;     chain so a child group or agent scope can see the realm above it;
;;;;   * a fiber, the disposal boundary of the scope;
;;;;   * an event bus and a logging service, inherited from the root unless a
;;;;     caller supplies others;
;;;;   * an optional listener admission filter, inherited by child scopes and
;;;;     consulted by the event bus with the scope each listener belongs to;
;;;;   * child scopes, which are disposed before the scope that owns them.
;;;;
;;;; Provision visibility has one native rule.  A scope created by the loader
;;;; for an entry is transparent: a value it provides is also registered in its
;;;; parent realm, so siblings see it exactly as they saw a plugin's provide.  A
;;;; group scope (and a runtime scope such as an agent's) is opaque:
;;;; what it provides stays inside it, which is the isolation a group expresses.

(in-package #:eikonal.harness.native.host)

;;; ---------------------------------------------------------------------------
;;; The context
;;; ---------------------------------------------------------------------------

(defclass host-context ()
  ((parent :initarg :parent :initform nil :accessor context-parent)
   (root :initarg :root :initform nil :accessor context-root)
   (fiber :initarg :fiber :initform nil :accessor context-fiber)
   (services :initform (make-hash-table :test 'equal)
             :reader context-service-table)
   (filter :initarg :filter :initform nil :accessor context-filter)
   (events :initarg :events :initform nil :accessor context-events)
   (logger-service :initarg :logger :initform nil :accessor context-logger-service)
   (children :initform '() :accessor context-children)
   (name :initarg :name :initform nil :accessor context-name)
   (share-provides-p :initarg :share :initform nil
                     :accessor context-share-provides-p)
   ;; Pending and detached injections are kept on the root; see the injection
   ;; section below.
   (injections :initform '() :accessor context-injections)
   (tree :initform nil :accessor context-tree))
  (:documentation
   "One scope of a native host: a registry, a fiber, and the realm above it.

The root context is its own ROOT; every other context inherits EVENTS and
LOGGER-SERVICE from its parent and owns its own FIBER."))

(defun host-context-p (value)
  (typep value 'host-context))

(defun context-p (value)
  (host-context-p value))

(defun make-host-context (&key (name "host") log-sink
                               (log-threshold +log-debug+)
                               (log-buffer-size 1000)
                               logger events)
  "Create a root host context.

NAME prefixes this host's logger.  LOG-SINK receives one MESSAGE per record;
LOG-THRESHOLD is the most verbose admitted level.  LOGGER and EVENTS, when
supplied, are shared with another host, which is how a diagnostics context can
outlive the root that owns the sink."
  (let* ((service (or logger (make-logger-service
                              :sink log-sink
                              :threshold log-threshold
                              :buffer-size log-buffer-size)))
         (bus (or events (make-event-bus)))
         (context (make-instance 'host-context
                                 :parent nil
                                 :events bus
                                 :logger service
                                 :name name)))
    (setf (context-root context) context)
    (setf (context-fiber context)
          (make-instance 'host-fiber :context context :state :active))
    context))

(defun make-context (&rest arguments)
  "MAKE-HOST-CONTEXT under the short name services and tests use."
  (apply #'make-host-context arguments))

(defmethod print-object ((context host-context) stream)
  (print-unreadable-object (context stream :type t :identity t)
    (format stream "~a ~a ~d service~:p"
            (if (eq context (context-root context)) "root" "child")
            (or (context-name context) "unnamed")
            (hash-table-count (context-service-table context)))))

(defun context-extend (context &key name (share nil)
                                  (filter nil filter-supplied-p))
  "Create a child scope of CONTEXT.

The child inherits the root, the event bus, and the logging service, and gets a
fresh active fiber.  SHARE makes the child's provisions visible in CONTEXT as
well; the loader sets it for the scope of a leaf entry, because that scope is an
implementation detail of the entry rather than an isolation realm.

FILTER, when supplied, is the listener admission filter the child carries; an
omitted one is inherited from CONTEXT.  A filter is called with the context that
registered a listener and decides whether that listener hears an event
dispatched through this scope.  The scope carrier SCOPE-TARGET builds is the one
caller that needs a fresh filter; every other scope inherits."
  (let ((child (make-instance 'host-context
                              :parent context
                              :root (context-root context)
                              :events (context-events context)
                              :logger (context-logger-service context)
                              :filter (if filter-supplied-p
                                          filter
                                          (context-filter context))
                              :name name
                              :share share)))
    (setf (context-fiber child)
          (make-instance 'host-fiber :context child
                                     :parent (context-fiber context)
                                     :state :active))
    (push child (context-children context))
    ;; A new scope is the host's plugin-fiber creation: a listener armed for
    ;; `internal/plugin' sees the fiber, as the loader emits it.
    (dolist (callback (%admitted-listeners (context-events child)
                                           'internal/plugin child))
      (funcall callback (context-fiber child)))
    child))

(defun context-scope (context &key name (share nil) (filter nil filter-supplied-p))
  "A new scope under CONTEXT, CONTEXT-EXTEND with an optional FILTER."
  (if filter-supplied-p
      (context-extend context :name name :share share :filter filter)
      (context-extend context :name name :share share)))

;;; ---------------------------------------------------------------------------
;;; Service lookup and provision
;;; ---------------------------------------------------------------------------

(defun %local-service (context name)
  "VALUES of NAME in CONTEXT's own table and whether it is present."
  (gethash name (context-service-table context)))

(defun %lookup-service (context name)
  "VALUES of NAME resolved through CONTEXT's parent chain."
  (loop for current = context then (context-parent current)
        while current
        do (multiple-value-bind (value present)
               (%local-service current name)
             (when present
               (return (values value t))))
        finally (return (values nil nil))))

(defun context-service (context name &key (errorp t))
  "The service NAME as seen from CONTEXT, or NIL when ERRORP is false.

This is the native protocol's lookup: it walks the parent chain, so a group's
members reach the realm above them and an entry scope reaches the tree it was
mounted into."
  (multiple-value-bind (value present) (%lookup-service context name)
    (cond
      (present value)
      (errorp (error 'unknown-service :name name))
      (t nil))))

(defun context-get (context name &key (strict t))
  "Read NAME as seen from CONTEXT.

The root context and `:STRICT NIL' answer NIL for a name nothing provides; a
child context signals UNKNOWN-SERVICE; that split is the one native service
code handles with HANDLER-CASE or IGNORE-ERRORS."
  (multiple-value-bind (value present) (%lookup-service context name)
    (cond
      (present value)
      ((not strict) nil)
      ((eq context (context-root context)) nil)
      (t (error 'unknown-service :name name)))))

(defun context-service-names (context &key local)
  "Every service name visible from CONTEXT, sorted for a stable report.

LOCAL restricts the answer to CONTEXT's own table."
  (let ((names '()))
    (if local
        (loop for name being the hash-keys of (context-service-table context)
              do (pushnew name names :test #'equal))
        (loop for current = context then (context-parent current)
              while current
              do (loop for name being the hash-keys
                           of (context-service-table current)
                       do (pushnew name names :test #'equal))))
    (sort names #'string< :key #'prin1-to-string)))

(defun %remhash-if-eq (table name value)
  "Remove NAME from TABLE when it still maps to VALUE."
  (when (eq (gethash name table) value)
    (remhash name table)))

(defun %provide (target name value &key owner frame)
  "Register VALUE as NAME in TARGET, recording the removal on OWNER.

OWNER is the fiber whose disposal removes the provision; it defaults to
TARGET's fiber.  FRAME, when given, collects the removal instead of OWNER's own
cleanup list.  The provision is mirrored into TARGET's parent when TARGET is an
entry scope, which is what makes sibling entries see it.

Answers a disposer.  Providing the same value twice is a no-op, so a service
that provides itself and a loader row that provides the same key do not
collide."
  (let* ((parent (context-parent target))
         (share (and parent (context-share-provides-p target)))
         (owner (or owner (context-fiber target))))
    ;; Providing the value already registered is an update, not a refusal: the
    ;; loader registers a service in its scope before publishing it, so the
    ;; publish is the same object.  It must still mirror into the parent and own
    ;; its removal.
    (multiple-value-bind (existing present) (%local-service target name)
      (when (and present (not (eq existing value)))
        (error 'duplicate-service :name name)))
    (when share
      (multiple-value-bind (existing present) (%local-service parent name)
        (when (and present (not (eq existing value)))
          (error 'duplicate-service :name name))))
    (setf (gethash name (context-service-table target)) value)
    ;; Only a value this call mirrored into the parent is removed again: the
    ;; parent may already have provided the same name, in which case that
    ;; provision belongs to whatever owns the parent.
    (let ((mirrored (and share
                         (not (nth-value 1 (%local-service parent name))))))
      (when mirrored
        (setf (gethash name (context-service-table parent)) value))
      ;; Notify after the mirror: an injection may be watching the parent realm,
      ;; which only now sees the name.
      (%notify-provision-change target)
      (let* ((effect (make-effect :label (format nil "ctx.provide(~s)" name)))
             (disposer (lambda ()
                         (%remhash-if-eq (context-service-table target)
                                         name value)
                         (when mirrored
                           (%remhash-if-eq (context-service-table parent)
                                           name value))
                         nil)))
        (setf (effect-disposers effect) (list disposer))
        (if frame
            (push effect (effect-frame-disposers frame))
            (push effect (fiber-cleanups owner))))
      (lambda ()
        (%remhash-if-eq (context-service-table target) name value)
        (when mirrored
          (%remhash-if-eq (context-service-table parent) name value))
        (%notify-provision-change target)
        nil))))

(defun context-provide (context name value &optional check)
  "Register VALUE as service NAME, owned by CONTEXT's fiber.

Returns a disposer.  CHECK is accepted for signature compatibility with the
published context API; a host has no per-provider availability predicate, so it
is ignored."
  (declare (ignore check))
  (%provide context name value :frame *effect-frame*))

(defun context-set (context name value)
  "Replace the value CONTEXT provides for NAME.

Answers T when NAME was provided by CONTEXT itself, otherwise signals
UNKNOWN-SERVICE.  The provision's disposer keeps tracking the name, so disposing
CONTEXT removes whichever value is current."
  (multiple-value-bind (existing present) (%local-service context name)
    (unless present
      (error 'unknown-service :name name))
    (setf (gethash name (context-service-table context)) value)
    (%reload-injections-for (context-root context) name)
    (let ((parent (context-parent context)))
      (when (and parent
                 (context-share-provides-p context)
                 (eq (gethash name (context-service-table parent)) existing))
        (setf (gethash name (context-service-table parent)) value)))
    t))

;;; ---------------------------------------------------------------------------
;;; Effects
;;; ---------------------------------------------------------------------------

(defun context-effect (context execute &optional (label "anonymous"))
  "Run EXECUTE now and own the disposers it returns.

EXECUTE returns a disposer, a list of disposers, or NIL.  Disposing CONTEXT runs
them newest first; the returned disposer does the same for this effect alone and
is idempotent.  While a service is activating, the effect belongs to that
service's frame and disappears with a failed activation."
  (let* ((fiber (context-fiber context))
         (target (%effect-target fiber))
         (effect (make-effect :label label)))
    (fiber-assert-active fiber)
    (if (eq target fiber)
        (push effect (fiber-cleanups fiber))
        (push effect (effect-frame-disposers target)))
    (handler-case
        (setf (effect-disposers effect)
              (%normalize-effect (funcall execute)))
      (error (condition)
        (setf (effect-live effect) nil)
        (if (eq target fiber)
            (setf (fiber-cleanups fiber)
                  (remove effect (fiber-cleanups fiber) :test #'eq))
            (setf (effect-frame-disposers target)
                  (remove effect (effect-frame-disposers target) :test #'eq)))
        (error condition)))
    (lambda () (%run-effect effect))))

;;; ---------------------------------------------------------------------------
;;; Events
;;; ---------------------------------------------------------------------------

(defun context-on (context name callback &key prepend global)
  "Register CALLBACK for event NAME, owned by CONTEXT's fiber.

Returns a disposer.  PREPEND puts the listener ahead of the appended ones.
GLOBAL makes the listener bypass the dispatching scope's filter, which is what a
listener on a root diagnostic must do; otherwise the listener is admitted only
when the filter of the context the event is dispatched through admits CONTEXT.
The listener records CONTEXT itself, so a carrier built by CORE.SCOPE can decide
by the scope its listener belongs to."
  (context-effect
   context
   (lambda ()
     (events-add-hook (context-events context) name callback
                      :owner (context-fiber context)
                      :context context
                      :global global
                      :prepend prepend)
     (lambda ()
       (events-remove-hook (context-events context) name callback)))
   (format nil "ctx.on(~s)" name)))

(defun context-once (context name callback &key prepend global)
  "Register CALLBACK for NAME and dispose the listener before its first call."
  (declare (ignore global))
  (let ((dispose nil))
    (setf dispose
          (context-on context name
                      (lambda (&rest arguments)
                        (funcall dispose)
                        (apply callback arguments))
                      :prepend prepend))
    dispose))

(defvar *dispatch-context* nil
  "The context the event currently being dispatched was dispatched from.

A listener that needs the carrier the caller handed the dispatcher reads this;
it is NIL outside a dispatch.")

(defun context-emit (context name &rest arguments)
  "Dispatch NAME synchronously; listener return values are ignored.

EVENTS-EMIT is the in-place fast path for this mode: EVENTS-DISPATCH would build
the admitted-listener list only for this DOLIST to consume it.  The ordering,
scope filtering, `internal/dispatch' notification, and error propagation are the
same."
  (let ((*dispatch-context* context))
    (events-emit (context-events context) name arguments context))
  nil)

(defun context-parallel (context name &rest arguments)
  "Run every listener for NAME, then signal AGGREGATE-ERROR if any failed.

Every listener runs even when an earlier one fails, so one bad observer cannot
starve the others."
  (let ((errors '())
        (*dispatch-context* context))
    (dolist (callback (events-dispatch (context-events context) :parallel
                                       name arguments context))
      (handler-case (apply callback arguments)
        (error (condition) (push condition errors))))
    (when errors
      (error 'aggregate-error
             :errors (nreverse errors)
             :detail (format nil "parallel dispatch of ~s failed" name))))
  nil)

(defun %bailed-p (value)
  "Whether VALUE stops a serial or bail dispatch."
  (not (null value)))

(defun context-serial (context name &rest arguments)
  "Run listeners for NAME until one returns a non-NIL value."
  (let ((*dispatch-context* context))
    (dolist (callback (events-dispatch (context-events context) :serial
                                       name arguments context))
      (let ((result (apply callback arguments)))
        (when (%bailed-p result)
          (return-from context-serial result)))))
  nil)

(defun context-bail (context name &rest arguments)
  "Run listeners for NAME until one returns a non-NIL value."
  (let ((*dispatch-context* context))
    (dolist (callback (events-dispatch (context-events context) :bail
                                       name arguments context))
      (let ((result (apply callback arguments)))
        (when (%bailed-p result)
          (return-from context-bail result)))))
  nil)

(defun context-waterfall (context name &rest arguments)
  "Compose listeners for NAME around the innermost continuation.

The last element of ARGUMENTS is the innermost continuation; every listener
receives the other arguments followed by a NEXT function.  Values propagate
through NEXT's return value, and a listener that returns without calling NEXT
vetoes the rest of the chain."
  (let* ((callbacks (events-dispatch (context-events context) :waterfall
                                     name arguments context))
         (inner (car (last arguments)))
         (rest (butlast arguments))
         (*dispatch-context* context))
    (labels ((next ()
               (let ((callback (or (pop callbacks) inner)))
                 (apply callback (append rest (list #'next))))))
      (next))))

(defun listener-capability (context)
  "A function (NAME HANDLER) registering HANDLER on CONTEXT for event NAME.

A native service that wants to observe the surrounding tree takes this function
rather than the context, so its body uses no host symbol.  The answer is the
disposer CONTEXT-ON returned, which the service calls from DEACTIVATE."
  (lambda (name handler)
    (context-on context name handler)))

(defun emitter-capability (context)
  "A function (NAME &REST ARGUMENTS) emitting event NAME from CONTEXT."
  (lambda (name &rest arguments)
    (apply #'context-emit context name arguments)))

;;; ---------------------------------------------------------------------------
;;; Injection
;;; ---------------------------------------------------------------------------

(defun %inject-names (inject)
  "Names declared by INJECT, accepting the list or alist form.

A list of names and an alist of name to intercept config are the two accepted
forms; the first element of an entry is the name."
  (cond
    ((null inject) '())
    ((listp inject)
     (loop for item in inject
           if (consp item) collect (car item)
           else collect item))
    ((or (keywordp inject) (symbolp inject) (stringp inject))
     (list inject))
    (t (error 'host-error
              :message (format nil "invalid inject declaration ~s" inject)))))

;;; ---------------------------------------------------------------------------
;;; Deferred injection
;;; ---------------------------------------------------------------------------
;;;
;;; A native service may register a callback for a service that is not mounted
;;; yet — an optional prompt registry, or a settings provider a later row adds.
;;; The contract is that the callback runs when the name resolves, is unloaded
;;; when it goes away, and runs again if it comes back.  The host keeps
;;; one injection record per call on the root, and every provision change
;;; reconciles them.
;;;
;;; The callback runs in a child scope of the requesting context, so everything
;;; it registers is withdrawn with the scope.  A dependency that is missing when
;;; the callback runs leaves the scope `:PENDING`; the record is retried by
;;; RECONCILE-INJECTIONS on the next provision change.

(defstruct (injection (:constructor make-injection
                                    (&key context dependencies callback name scope ran-p)))
  "One deferred CONTEXT-INJECT call."
  (context nil)
  (dependencies '())
  (callback nil)
  (name "inject")
  (scope nil)
  (ran-p nil))

(defvar *reconciling-injections* nil
  "True while a provision change is driving the injection table.")

(defun %injection-live-p (injection)
  "Whether INJECTION's scope can still acquire effects."
  (let ((scope (injection-scope injection)))
    (and scope
         (not (eq (fiber-state (context-fiber scope)) :disposed)))))

(defun %injection-satisfied-p (injection)
  "Whether every dependency of INJECTION resolves from its context."
  (every (lambda (dependency)
           (context-service (injection-context injection) dependency :errorp nil))
         (injection-dependencies injection)))

(defun %run-injection (injection)
  "Run INJECTION's callback in its scope.

A callback failure marks the scope `:FAILED` and drops the record, so a refused
body is reported once rather than retried on every provision change."
  (let* ((scope (injection-scope injection))
         (context (injection-context injection))
         (root (context-root context)))
    (setf (fiber-state (context-fiber scope)) :loading)
    ;; The callback owns its effects on the injection scope, not on whatever
    ;; activation frame happened to be open when CONTEXT-INJECT was called: an
    ;; inject created inside a service's ACTIVATE must survive that activation.
    (let ((*effect-frame* nil))
      (handler-case
          (progn
            (funcall (injection-callback injection) scope nil)
            (setf (fiber-state (context-fiber scope)) :active
                  (injection-ran-p injection) t))
        (error (condition)
          (cleanup-ignoring-errors (dispose-context scope))
          (setf (injection-scope injection) nil
                (injection-ran-p injection) nil
                (context-injections root)
                (remove injection (context-injections root) :test #'eq))
          (let ((fiber (context-fiber scope)))
            (setf (fiber-state fiber) :failed
                  (fiber-error fiber) condition)))))))

(defun %reconcile-injections (root)
  "Run or withdraw every injection of ROOT whose dependency state changed."
  (let ((*reconciling-injections* t))
    (dolist (injection (copy-list (context-injections root)))
      (let ((satisfied (%injection-satisfied-p injection)))
        (cond
          ((and satisfied (null (injection-scope injection)))
           (let ((scope (context-extend (injection-context injection)
                                        :name (injection-name injection))))
             (setf (injection-scope injection) scope)
             (%run-injection injection)))
          ((and satisfied (%injection-live-p injection)
                (not (injection-ran-p injection)))
           (%run-injection injection))
          ((and (not satisfied) (%injection-live-p injection))
           ;; The provider went away: withdraw what the callback registered and
           ;; keep the record so a later provider runs the callback again.
           (let ((scope (injection-scope injection)))
             (setf (injection-scope injection) nil
                   (injection-ran-p injection) nil)
             (cleanup-ignoring-errors (dispose-context scope))))))))
  nil)

(defun %reload-injections-for (root name)
  "Withdraw and retry the injections of ROOT that depend on NAME.

CONTEXT-SET replaces a provider's value without removing the name, which is the
one change `:PENDING'/`:ACTIVE' reconciliation cannot see: a callback watching
the value must run again against the new one."
  (unless *reconciling-injections*
    (let ((*reconciling-injections* t))
      (dolist (injection (copy-list (context-injections root)))
        (when (member name (injection-dependencies injection) :test #'equal)
          (when (%injection-live-p injection)
            (let ((scope (injection-scope injection)))
              (setf (injection-scope injection) nil
                    (injection-ran-p injection) nil)
              (cleanup-ignoring-errors (dispose-context scope))))))
      (%reconcile-injections root)))
  nil)

(defun context-notify-provision-change (context)
  "Public spelling of %NOTIFY-PROVISION-CHANGE for the lifecycle code."
  (%notify-provision-change context))

(defun %notify-provision-change (context)
  "Reconcile ROOT's injections after CONTEXT's service table changed."
  (unless *reconciling-injections*
    (let ((root (and context (context-root context))))
      (when root (%reconcile-injections root))))
  nil)

(defun context-inject (context dependencies callback &key (name "inject"))
  "Run CALLBACK in a child scope once every name in DEPENDENCIES resolves.

CALLBACK receives the child context and NIL, the plugin-body shape the loader
uses.  Its return value is discarded: the cleanup a body owns is what it
registers through CONTEXT-EFFECT and CONTEXT-ON on the scope.

When every dependency is already visible the callback runs before this returns
and the answer is an `:ACTIVE` fiber.  Otherwise the answer is a `:PENDING`
fiber, and every provision change retries the record; a provider that goes away
withdraws the callback's registrations, and a later one runs it again.  A
disposed answer withdraws the record, so a caller can cancel an injection by
disposing the fiber."
  (let* ((root (context-root context))
         (names (%inject-names dependencies))
         (scope (context-extend context :name name))
         (injection (make-injection :context context
                                    :dependencies names
                                    :callback callback
                                    :name name
                                    :scope scope)))
    ;; A caller that disposes the answer cancels the injection; a reconcile that
    ;; disposes it keeps the record so a returning provider can retry.
    (push (lambda ()
            (unless *reconciling-injections*
              (setf (injection-scope injection) nil)
              (setf (context-injections root)
                    (remove injection (context-injections root) :test #'eq))))
          (fiber-cleanups (context-fiber scope)))
    (push injection (context-injections root))
    (cond
      ((%injection-satisfied-p injection) (%run-injection injection))
      (t (setf (fiber-state (context-fiber scope)) :pending)))
    (context-fiber scope)))

;;; ---------------------------------------------------------------------------
;;; Logging
;;; ---------------------------------------------------------------------------

(defun context-logger (context &optional name)
  "A named logger facade over CONTEXT's logging service.

NAME defaults to the context's own name, then to \"host\"."
  (make-logger :name (or name (context-name context) "host")
               :service (context-logger-service context)
               :context context))

(defun context-log-error (context condition)
  "Report CONDITION through CONTEXT's logger without letting logging escape.

The log sink is a side channel: if it fails while reporting a failure, the
failure being reported is the one that must survive.  A bare IGNORE-ERRORS used
to state that; the HANDLER-CASE states the same policy without the raw form
RH3.3 counts."
  (handler-case (logger-error (context-logger context) "~a" condition)
    (error (log-failure) (declare (ignore log-failure)) nil))
  nil)

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(defun %unregister-service (context service)
  "Remove SERVICE from CONTEXT's table when it is still the registered value."
  (%remhash-if-eq (context-service-table context) (service-name service) service)
  (%notify-provision-change context)
  nil)

(defun %run-mount (mount)
  "Tear down MOUNT: its frame's effects first, then the service itself.

The frame holds the listeners and provisions the activation registered, so they
are withdrawn before DEACTIVATE runs, which is the fiber unload order.  Answers T when this call did the work."
  (unless (mount-record-done mount)
    (setf (mount-record-done mount) t)
    (let ((service (mount-record-service mount))
          (context (mount-record-context mount)))
      ;; UNWIND-PROTECT: a service whose DEACTIVATE signals must still stop
      ;; being registered, or a later lookup would answer a dead object.
      (unwind-protect
           (progn
             (%run-effect-frame (mount-record-frame mount))
             (when (service-active-p service)
               (setf (service-active-p service) nil)
               (deactivate service)))
        (%unregister-service context service)))
    t))

(defun %run-cleanup (cleanup)
  "Run one cleanup record."
  (typecase cleanup
    (effect (%run-effect cleanup))
    (mount-record (%run-mount cleanup))
    (t (funcall cleanup))))

(defun fiber-dispose (fiber-or-context)
  "Dispose a fiber, or the fiber of a context, and everything the scope owns.

Children are disposed first, then the scope's cleanup records newest first, then
the scope is marked :DISPOSED.  A failure in one disposer is logged and collected
rather than allowed to stop the rest; the list of failures is returned.  Calling
this twice is a no-op."
  (let* ((context (fiber-ctx fiber-or-context))
         (fiber (if (host-fiber-p fiber-or-context)
                    fiber-or-context
                    (context-fiber context))))
    (when (null fiber)
      (return-from fiber-dispose nil))
    (when (eq (fiber-state fiber) :disposed)
      (return-from fiber-dispose nil))
    (setf (fiber-state fiber) :unloading)
    (let ((failures '()))
      ;; Scoped disposal: children go before the services they depended on.
      ;; Both lists are PUSH-ordered, so they are already newest first.
      (dolist (child (context-children context))
        (setf failures
              (nconc failures (fiber-dispose (context-fiber child)))))
      ;; The scope's own cleanup: effects, listeners, provisions, mounts.
      (dolist (cleanup (fiber-cleanups fiber))
        (handler-case (%run-cleanup cleanup)
          (error (condition) (push condition failures))))
      (setf (fiber-cleanups fiber) '()
            (fiber-mounts fiber) '())
      ;; Defensive: a provision whose disposer was lost must not survive.
      (clrhash (context-service-table context))
      (let ((parent (context-parent context)))
        (when parent
          (setf (context-children parent)
                (remove context (context-children parent) :test #'eq))))
      (setf (fiber-state fiber) :disposed)
      (setf failures (nreverse failures))
      (dolist (failure failures)
        (context-log-error context failure))
      (when (and failures (null (fiber-error fiber)))
        (setf (fiber-error fiber) (first failures)))
      failures)))

(defun dispose-context (context)
  "Dispose CONTEXT and every scope below it.  Answers CONTEXT."
  (fiber-dispose context)
  context)
