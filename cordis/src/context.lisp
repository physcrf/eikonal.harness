;;;; context.lisp --- root and child dependency containers
;;;;
;;;; Port of vendor/cordis/src/context.ts.
;;;;
;;;; The TypeScript original returns a Proxy from the constructor so that
;;;; `ctx.foo` resolves a service and `Context.is` brands every context across
;;;; realms.  Here a context is a plain CLOS object: services are read with
;;;; CONTEXT-GET, and EXTEND/ISOLATE/INTERCEPT build child contexts that
;;;; delegate to their parent.
;;;;
;;;; The original uses prototype chains for the metadata inheritance of
;;;; `extend()`.  This port stores a PARENT pointer instead and walks it, which
;;;; is the same relation expressed directly.

(in-package #:cordis)

(defclass context ()
  ((parent :initarg :parent :initform nil :accessor context-parent)
   ;; Every slot below PARENT is inherited by CONTEXT-EXTEND, except those named
   ;; in *CONTEXT-NON-INHERITED-SLOTS*.  The inherited ones deliberately have no
   ;; initform, so a child can tell "the caller passed NIL" from "the caller
   ;; passed nothing" with SLOT-BOUNDP: that is what lets a caller clear a
   ;; shadow or receiver on a child while an omitted keyword still inherits.
   (root :initarg :root :accessor context-root)
   (fiber :initarg :fiber :accessor context-fiber)
   (shadow :initarg :shadow :accessor context-shadow)
   (filter :initarg :filter :accessor context-filter)
   (receiver :initarg :receiver :accessor context-receiver)
   (events :initarg :events :accessor context-events)
   (logger-service :initarg :logger :accessor context-logger-service)
   (reflect :initarg :reflect :accessor context-reflect)
   (registry :initarg :registry :accessor context-registry)
   (isolate-table :initarg :isolate :initform (make-hash-table :test 'equal)
                  :accessor context-isolate-table)
   (intercept-table :initarg :intercept :initform (make-hash-table :test 'equal)
                    :accessor context-intercept-table)
   ;; When true, a service provided in this context gets a scope-local isolate
   ;; label instead of the root label.  CREATE-SCOPE sets it for agent scopes.
   (auto-isolate-p :initform nil :accessor context-auto-isolate-p))
  (:documentation
   "Dependency container for Cordis plugins.

A context resolves service names to implementations, owns the fiber of the
plugin running in it, and carries the isolate and intercept metadata that child
contexts inherit."))

(defparameter *context-non-inherited-slots* '(parent isolate-table intercept-table)
  "Slots a derived context never inherits from the parent context.

PARENT is the child's own link upward, so inheriting it would reassign that link.
ISOLATE-TABLE and INTERCEPT-TABLE each have an initform and belong to the context
that declared them, so a child starts with its own empty tables and can add an
isolation label or an intercept entry without writing to its parent.  This list
is explicit rather than implied by \"has an initform\", because that is not a rule
anyone reading the class would infer.")

(defun context-inherited-slots ()
  "Names of the slots CONTEXT-EXTEND copies from the parent.

Derived from the class rather than written out, so that adding a slot to CONTEXT
makes it inherit by default.  The hand-written list this replaces was a second
copy of the slot list and had already drifted from it."
  (loop for slot in (%class-slots (find-class 'context))
        for name = (%slot-definition-name slot)
        unless (member name *context-non-inherited-slots* :test #'eq)
          collect name))

(defmethod initialize-instance :after ((ctx context) &key parent)
  "Copy every inherited slot PARENT holds that CTX was not given.

The method takes no `&allow-other-keys`: that keyword, on any applicable
method, makes MAKE-INSTANCE skip its initialization-argument validation, which
is what reports an unknown override in CONTEXT-EXTEND."
  (when parent
    (dolist (slot (context-inherited-slots))
      (unless (slot-boundp ctx slot)
        (when (slot-boundp parent slot)
          (setf (slot-value ctx slot) (slot-value parent slot)))))))

(defun make-context ()
  "Create the root context and install the built-in services."
  (let ((ctx (make-instance 'context :parent nil
                                     :shadow nil :filter nil :receiver nil)))
    (setf (context-root ctx) ctx)
    ;; The root fiber comes first: the events and logger services register
    ;; their own hooks as effects on it.
    (setf (context-fiber ctx) (make-root-fiber ctx))
    (setf (context-reflect ctx) (make-reflect-service ctx))
    (setf (context-registry ctx) (make-registry-service ctx))
    (setf (context-events ctx) (make-events-service ctx))
    (setf (context-logger-service ctx) (make-logger-service ctx))
    ctx))

(defun context-p (value)
  "Return T when VALUE is a Cordis context."
  (typep value 'context))

(defmethod print-object ((ctx context) stream)
  "Print CTX as ROOT or CHILD plus its fiber's lifecycle state.

The type name comes from the printed object rather than a literal, so a subclass
inherits the method and still prints its own class name.  A context is printed
while MAKE-CONTEXT is still wiring its services in, and ROOT and FIBER have no
initform, so both reads are guarded."
  (print-unreadable-object (ctx stream :type t :identity t)
    (let ((root-p (and (slot-boundp ctx 'root) (eq (context-root ctx) ctx)))
          (fiber (and (slot-boundp ctx 'fiber) (context-fiber ctx))))
      (format stream "~:[child~;root~]~@[ ~a~]"
              root-p
              (and fiber (fiber-state-name fiber))))))

(defmethod describe-object ((ctx context) stream)
  "Describe CTX's place in the tree and its local tables for the REPL."
  (let ((root-p (and (slot-boundp ctx 'root) (eq (context-root ctx) ctx)))
        (fiber (and (slot-boundp ctx 'fiber) (context-fiber ctx)))
        (parent (and (slot-boundp ctx 'parent) (context-parent ctx))))
    (format stream "~&~a~%  role: ~a~%  fiber: ~a~%  parent: ~a~%"
            ctx
            (if root-p "root" "child")
            (if fiber (fiber-state-name fiber) "(none)")
            (or parent "(none)"))
    (format stream "  intercepts: ~d~%  isolates: ~d~%"
            (hash-table-count (context-intercept-table ctx))
            (hash-table-count (context-isolate-table ctx)))))

;;; ---------------------------------------------------------------------------
;;; Derived contexts
;;; ---------------------------------------------------------------------------

(defun context-extend (ctx &rest overrides)
  "Create a child context inheriting from CTX, with OVERRIDES applied.

OVERRIDES is a plist of context initargs (:FIBER, :SHADOW, :FILTER, :RECEIVER,
:ISOLATE, :INTERCEPT, :ROOT, :EVENTS, :LOGGER, :REFLECT, :REGISTRY).  An
unknown key is a program error, which MAKE-INSTANCE already reports.  The
parent is never mutated.

The original expresses this relation with `Object.create` and a prototype
chain.  Here MAKE-INSTANCE does the slot work and INITIALIZE-INSTANCE copies
what the caller left out, while the isolate and intercept tables always start
empty so a child can add entries without writing to its parent."
  (apply #'make-instance 'context :parent ctx overrides))

(defun context-reparent (ctx parent)
  "Point CTX at PARENT and refresh everything CTX inherits from it.

Stands in for re-pointing a JavaScript context's prototype, which is what the
loader does when it attaches an entry to its group and when it moves one entry
between groups.  Under a prototype chain every property the object does not hold
itself is delegated, so re-pointing re-resolves those properties for free.  Here
a context copies what it inherits at construction, so the copies are refreshed
here to the same effect.

Only the inherited slots are touched.  PARENT itself and the isolate and
intercept tables are CTX's own, which is what keeps a reparented context from
writing to its new parent's scope.  PARENT is returned."
  (setf (context-parent ctx) parent)
  (dolist (slot (context-inherited-slots))
    (when (slot-boundp parent slot)
      (setf (slot-value ctx slot) (slot-value parent slot))))
  ctx)

(defun context-isolate (ctx name &optional label)
  "Create a child context with an independent service scope for NAME.

Below the returned context, reads and writes of NAME resolve against LABEL
instead of the parent's scope, so a different implementation can be provided
without affecting the parent.  Passing the same LABEL to two ISOLATE calls
joins their scopes."
  (let ((child (context-extend ctx)))
    (setf (gethash name (context-isolate-table child))
          (or label (gensym (string name))))
    child))

(defun context-intercept (ctx name config)
  "Create a child context adding intercept CONFIG for service NAME.

Plugins loaded under the result see CONFIG merged into that service's resolved
config; ancestor entries keep lower precedence."
  (let ((child (context-extend ctx)))
    (setf (gethash name (context-intercept-table child)) config)
    child))

(defun context-isolate-label (ctx name)
  "Resolve the isolation label for NAME as seen from CTX.

Walks toward the root and returns the nearest label, or NIL when NAME has no
scope anywhere in the chain."
  (loop for current = ctx then (context-parent current)
        while current
        do (let ((table (context-isolate-table current)))
             (when table
               (multiple-value-bind (label present) (gethash name table)
                 (when present (return label)))))))

;;; ---------------------------------------------------------------------------
;;; Service access
;;; ---------------------------------------------------------------------------

(defparameter *built-in-properties*
  '(("FIBER" . context-fiber)
    ("PARENT" . context-parent)
    ("ROOT" . context-root)
    ("EVENTS" . context-events)
    ("LOGGER" . context-logger-service)
    ("REFLECT" . context-reflect)
    ("REGISTRY" . context-registry))
  "The context's own properties, keyed by the name the original spells.

The original reads these off the context as string keys, so they are matched by
name rather than by identity: a caller's symbol for `events` lives in the
caller's package and is not EQ to this one.  Declared services are not
affected, since those are matched by the caller's own symbol.")

(defun context-slot-value (ctx name)
  "Return (VALUES T VALUE) when NAME is a built-in context property of CTX."
  (let ((accessor (serapeum:assocdr (string name) *built-in-properties*
                                    :test #'string=)))
    (if accessor
        (values t (funcall accessor ctx))
        (values nil nil))))

(defun context-service-lookup (ctx name)
  "Walk the fiber chain from CTX looking for an active implementation of NAME.

Signals when the name is required by an inactive fiber, escapes the isolation
scope, or reaches the root without a provider — the same three failure modes as
the original proxy trap.

A fiber that has unloaded holds no resolved-dependency table, so the original's
proxy trap stops enforcing the inject requirement there and reads the reflection
store instead (`if (ctx.fiber.runtime) ... else ctx.reflect.get(prop, false)').
That is what lets a stale holder of a service still reach a dependency some other
fiber keeps providing, so one such read is attempted before the refusal."
  (let ((key (context-isolate-label ctx name))
        (fiber (if (context-shadow ctx)
                   (context-fiber (context-shadow ctx))
                   (context-fiber ctx))))
    (loop
      (let ((impl (and (fiber-store fiber) (gethash name (fiber-store fiber)))))
        (when impl
          (return (impl-value impl))))
      (when (hash-has-key-p (fiber-inject fiber) name)
        (let ((impl (and (null (fiber-store fiber))
                         (reflect-get-impl (context-reflect ctx) ctx name
                                           :strict nil))))
          (when impl
            (return (impl-value impl))))
        (error 'cannot-get-error :name name
                                 :reason "as a required service in an inactive context"))
      ;; The walk is over: the root fiber declares no dependencies, so reaching
      ;; it means nothing below provides NAME.
      (when (typep fiber 'root-fiber)
        (error 'cannot-get-error :name name))
      (let ((parent (fiber-parent fiber)))
        (unless (equal (context-isolate-label parent name) key)
          (error 'cannot-get-error :name name))
        (setf fiber (context-fiber parent))))))

(defun context-get (ctx name &key (strict t))
  "Read the property NAME from CTX.

Built-in context properties resolve directly.  A declared accessor is invoked.
Everything else is a service lookup: on the root context missing services
return NIL, while under a plugin the lookup runs the `internal/get` waterfall
and then walks the fiber chain, signalling when NAME cannot be resolved.

STRICT, used only on the root context, restricts the result to implementations
whose providing fiber is active."
  (multiple-value-bind (known value) (context-slot-value ctx name)
    (when known (return-from context-get value)))
  (let* ((reflect (context-reflect ctx))
         (prop (gethash name (reflect-props reflect))))
    (when (and prop (eq (prop-kind prop) :accessor))
      (return-from context-get (funcall (prop-getter prop) ctx)))
    ;; The root context has no plugin fiber to run the waterfall against, so a
    ;; lookup there reads the reflection store directly.
    (if (typep (context-fiber ctx) 'root-fiber)
        (reflect-get reflect ctx name :strict strict)
        (context-waterfall ctx 'internal/get ctx name
                           (lambda (target name next)
                             (declare (ignore next))
                             (context-service-lookup target name))))))

(defun context-set (ctx name value)
  "Write the property NAME on CTX.

A declared accessor uses its own setter and returns that setter's boolean (NIL
when the accessor is read-only).  Otherwise the name must be a provided service
owned by CTX's fiber."
  (let* ((reflect (context-reflect ctx))
         (prop (gethash name (reflect-props reflect))))
    (when (and prop (eq (prop-kind prop) :accessor))
      (let ((setter (prop-setter prop)))
        (return-from context-set
          (if setter (funcall setter value ctx) nil))))
    ;; The original routes every non-accessor write through `internal/set', which
    ;; is a documented extension point; the root context has no plugin fiber to run
    ;; a waterfall against, so it writes the reflection store directly — the same
    ;; split CONTEXT-GET makes for `internal/get'.
    (if (typep (context-fiber ctx) 'root-fiber)
        (reflect-set reflect ctx name value)
        (context-waterfall ctx 'internal/set ctx name value
                           (lambda (target prop-name inner-value next)
                             (declare (ignore next))
                             (reflect-set (context-reflect target) target
                                          prop-name inner-value))))))

;;; ---------------------------------------------------------------------------
;;; Registrations
;;; ---------------------------------------------------------------------------

(defun context-provide (ctx name value &optional check)
  "Register VALUE as service NAME, owned by CTX's fiber.

Returns a disposer unregistering the service.  NAME becomes visible to
dependents in the same isolation scope once the fiber is active, and is
unregistered when the disposer runs or the fiber unloads.

CHECK, when supplied, is a predicate of the reading context deciding whether
dependents may load against this service; it stands in for the original's
`Service.check` symbol-keyed method, whose `this` is that context."
  (reflect-provide (context-reflect ctx) ctx name value check))

(defun context-accessor (ctx name getter &optional setter)
  "Define a computed context property NAME backed by GETTER and SETTER.

GETTER is called with the reading context; SETTER with (VALUE CONTEXT) and
returns a boolean.  Removed when CTX's fiber unloads."
  (reflect-accessor (context-reflect ctx) ctx name getter setter))

(defun context-mixin (ctx source keys)
  "Expose selected members of a service as context properties.

SOURCE is a service name; KEYS is a list whose elements are either a member
name or a (MEMBER . CTX-NAME) cons.  Each created accessor forwards to
SERVICE-MEMBER of the resolved service."
  (reflect-mixin (context-reflect ctx) ctx source keys))

(defun context-effect (ctx execute &optional (label "anonymous"))
  "Register a cleanup-aware effect on CTX's fiber."
  (fiber-effect (context-fiber ctx) execute label))

;;; ---------------------------------------------------------------------------
;;; Plugins
;;; ---------------------------------------------------------------------------

(defun context-plugin (ctx plugin &optional config)
  "Load PLUGIN in CTX and return its fiber.

PLUGIN is a name registered by DEFPLUGIN/DEFSERVICE, a function, a CLOS class
(or class name), or an object with an APPLY method.  CONFIG is validated
against the plugin's declared validator."
  (registry-plugin (context-registry ctx) ctx plugin config))

(defun context-inject (ctx deps callback)
  "Run CALLBACK once the services in DEPS are available.

Shorthand for loading `{ inject: deps, apply: callback }`: the callback is
unloaded and re-run whenever a required service changes."
  (registry-inject (context-registry ctx) ctx deps callback))
