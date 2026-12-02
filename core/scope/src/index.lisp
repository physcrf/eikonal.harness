;;;; index.lisp --- scope identity, the parent chain, and event carriers
;;;;
;;;; Port of packages/core/scope/src/index.ts.
;;;;
;;;; The container is EIKONAL.HARNESS.NATIVE.HOST's context.  A scope tag is
;;;; recorded in a weak table keyed by context, and SCOPE-OF walks the parent
;;;; chain for it, where the original writes a symbol-keyed own property and
;;;; reads it through the prototype chain.  Both resolve the nearest tag, so a
;;;; derived context inherits its ancestor's scope.
;;;;
;;;; A carrier is a host scope derived from the dispatching context, not an
;;;; opaque receiver object.  A Common Lisp listener has no `this', so the host
;;;; event bus reads the admission filter off the dispatching context itself and
;;;; calls it with the context that registered the listener; SCOPE-TARGET
;;;; therefore takes that dispatching context as well as the subject.  One
;;;; consequence: a scope-tagged `internal/dispatch' listener is filtered by the
;;;; carrier, where the original emits that diagnostic without a receiver at all.
;;;; The filter itself is HOST-CONTEXT's own context-filter slot (the minimal
;;;; per-context listener filter the host used to lack); CONTEXT-SCOPE with
;;;; `:filter' installs the one a carrier carries.
;;;;
;;;; BASE's filter is reached through the SCOPE-BASE-ADMITS-P generic function
;;;; rather than a symbol-keyed property.  The original's
;;;; `baseFilter.call(base, ctx)' is the same relation, since the receiver is the
;;;; generic function's first argument.
;;;;
;;;; `Scoped<T>'s brand is a type-level device with no runtime counterpart; the
;;;; carrier table is what distinguishes a carrier from its subject.
;;;; CREATE-SCOPE is synchronous, because CONTEXT-SCOPE runs no plugin body to
;;;; await.  DISPOSE and RAW-DISPOSE both run the scope fiber's disposal, which is
;;;; synchronous and idempotent, so there is no quiescence promise for racing
;;;; calls to share.  NIL is not a valid scope key: the original compares keys by
;;;; identity and its `undefined' means absence; here NIL plays that second role.
;;;;
;;;; A NON-HOST CONTEXT (the two-argument constructor the standard driver still
;;;; uses until its native services move off Cordis) takes the same operations
;;;; through the functions its class's own package exports.  That adapter is one
;;;; place, marked below, and disappears with the last Cordis context; nothing
;;;; else in this module names that container.

(in-package #:eikonal.harness.core.scope)

;;; ---------------------------------------------------------------------------
;;; The context operations, over the host and over a foreign context
;;; ---------------------------------------------------------------------------

(defun %foreign-package (object class-name)
  "The package of the first class in OBJECT's precedence list named CLASS-NAME.

Used to recognize the one container the standard driver still has, and to find
the package that defines its operations.  The package is not necessarily the one
that defined OBJECT's own class: CORDIS-LOADER:ENTRY-CONTEXT is a CORDIS
context, but CORDIS-LOADER does not export the context operations.  Walking the
precedence list finds the class the operations actually belong to, and looking
those operations up by name keeps this module free of that container's symbols."
  (loop for class in (sb-mop:class-precedence-list (class-of object))
        for package = (symbol-package (class-name class))
        when (and package
                  (let ((symbol (find-symbol class-name package)))
                    (and symbol
                         (find-class symbol nil)
                         (eq (find-class symbol nil) class))))
          return package))

(defun %foreign-class (object name)
  "OBJECT's class when a class in its precedence list is named NAME."
  (let ((package (%foreign-package object name)))
    (and package
         (find-class (find-symbol name package) nil))))

(defun %foreign-context-p (object)
  "Return T when OBJECT is a context of a container other than the host."
  (and (not (host-context-p object))
       (not (null (%foreign-class object "CONTEXT")))))

(defun %foreign-service-p (object)
  "Return T when OBJECT is a service of a container other than the host."
  (and (not (typep object 'service))
       (not (null (%foreign-class object "SERVICE")))))

(defun %foreign-call (object name &rest arguments)
  "Call the operation NAME on OBJECT, in the package that exports it.

The defining package is not necessarily the one that defined OBJECT's own class:
CORDIS-LOADER:ENTRY-CONTEXT is a CORDIS context, and CORDIS:PLUGIN-FIBER is a
CORDIS fiber, but neither leaf package exports the operations.  Walking the
precedence list and taking the first package that exports NAME finds them, and
looking the operation up by name keeps this module free of that container's
symbols."
  (let ((symbol
          (loop for class in (sb-mop:class-precedence-list (class-of object))
                for package = (symbol-package (class-name class))
                for candidate = (and package (find-symbol name package))
                when (and candidate (fboundp candidate))
                  return candidate)))
    (unless symbol
      (error 'simple-error
             :format-control "no context operation ~a for ~s"
             :format-arguments (list name object)))
    (apply (symbol-function symbol) arguments)))

(defun %context-parent* (context)
  (if (host-context-p context)
      (context-parent context)
      (%foreign-call context "CONTEXT-PARENT" context)))

(defun %context-filter* (context)
  (if (host-context-p context)
      (context-filter context)
      (%foreign-call context "CONTEXT-FILTER" context)))

(defun %context-extend-filter (context filter)
  "A child of CONTEXT carrying FILTER as its listener admission filter."
  (if (host-context-p context)
      (context-scope context :filter filter)
      (%foreign-call context "CONTEXT-EXTEND" context :filter filter)))

(defun %context-effect* (context thunk label)
  (if (host-context-p context)
      (context-effect context thunk label)
      (%foreign-call context "CONTEXT-EFFECT" context thunk label)))

(defun %fiber-dispose* (fiber)
  (if (host-fiber-p fiber)
      (fiber-dispose fiber)
      (%foreign-call fiber "FIBER-DISPOSE" fiber)))

(defun %fiber-context* (fiber)
  (if (host-fiber-p fiber)
      (fiber-ctx fiber)
      (%foreign-call fiber "FIBER-CTX" fiber)))

(defun %set-auto-isolate (context value)
  "Set CONTEXT's auto-isolate flag when its container has one.

The host does not isolate services by context; a scope is an ownership boundary
and its provisions stay visible through the parent chain.  A foreign container
keeps its own flag, which is what its agent-scoped services read."
  (unless (host-context-p context)
    (let ((symbol
            (loop for class in (sb-mop:class-precedence-list (class-of context))
                  for package = (symbol-package (class-name class))
                  for candidate = (and package (find-symbol "CONTEXT-AUTO-ISOLATE-P" package))
                  when (and candidate (fboundp `(setf ,candidate)))
                    return candidate)))
      (when symbol
        (funcall (fdefinition `(setf ,symbol)) value context))))
  value)

;;; ---------------------------------------------------------------------------
;;; Scope identity and the parent chain
;;; ---------------------------------------------------------------------------

(defvar *scope-parents* (make-hash-table :test 'eq :weakness :key)
  "The enclosing scope key of each bound key.

Weakness is the original's WeakMap: a key nobody retains cannot be walked to, so
its link is not worth keeping.  This relation carries both directions of scope
nesting — a child scope inherits its ancestors' layers, and an ancestor-tagged
listener is admitted to a descendant's events.")

(defvar *scope-tags* (make-hash-table :test 'eq :weakness :key)
  "The scope key written on each tagged context.")

(defvar *carrier-keys* (make-hash-table :test 'eq :weakness :key)
  "The routing key of each carrier built by SCOPE-TARGET.

Presence is what distinguishes a carrier from a non-carrier, so a carrier for an
unscoped subject is representable.")

(defun %link-scope-parent (key parent)
  "Link PARENT as KEY's enclosing scope, rejecting a link that closes a cycle.

Every chain consumer walks parents to the root, so a cycle would hang all of
them; the check is shared by the bind and every rebind."
  (loop for cursor = parent then (scope-parent-of cursor)
        while cursor
        do (when (eq cursor key)
             (error 'scope-cycle-error)))
  (setf (gethash key *scope-parents*) parent))

(defun bind-scope-parent (key parent)
  "Bind PARENT as KEY's enclosing scope, once.

A key that already has a parent cannot be re-bound here: there is no open
re-link path, so a scope's ancestry cannot be moved by anyone but the original
binder, who alone receives the rebind function.  That function takes the new
parent and applies the same cycle check as this bind."
  (when (nth-value 1 (gethash key *scope-parents*))
    (error 'scope-already-bound-error))
  (%link-scope-parent key parent)
  (lambda (next) (%link-scope-parent key next)))

(defun scope-parent-of (key)
  "KEY's enclosing scope key, or NIL for a root scope."
  (and key (gethash key *scope-parents*)))

(defun scope-chain-of (key)
  "The chain from KEY to its root ancestor, nearest first."
  (loop for cursor = key then (scope-parent-of cursor)
        while cursor
        collect cursor))

(defun scope-of (ctx)
  "The nearest scope tag inherited by CTX, or NIL for an unscoped context."
  (loop for cursor = ctx then (%context-parent* cursor)
        while cursor
        do (multiple-value-bind (key present) (gethash cursor *scope-tags*)
             (when present (return key)))))

;;; ---------------------------------------------------------------------------
;;; Minting
;;; ---------------------------------------------------------------------------

(defstruct (scope (:constructor %make-scope (ctx fiber)))
  "A minted registration scope and its disposal boundary.

CTX is the context scope-owned registrations are made through, and FIBER the
backing context's fiber that owns them."
  (ctx nil)
  (fiber nil))

(defun %scope-plugin (ctx config)
  "The no-op plugin a foreign container mounts every scope as.

A host scope is a context with its own fiber, so no plugin is needed there; this
keeps the foreign container's own registration shape."
  (declare (ignore ctx config))
  nil)

(defun create-scope (ctx key &key parent auto-isolate)
  "Mint a scope under CTX, answering its SCOPE record.

KEY is the opaque identity used for listener routing; PARENT, when supplied,
becomes KEY's enclosing scope.  The scoped context inherits the minting
context's dependency API and owns every registration made through it."
  (when parent (bind-scope-parent key parent))
  (let* ((scoped
           (if (host-context-p ctx)
               (context-scope ctx)
               (let* ((fiber (%foreign-call ctx "CONTEXT-PLUGIN"
                                            ctx #'%scope-plugin))
                      (inner (%fiber-context* fiber)))
                 (%foreign-call inner "CONTEXT-EXTEND" inner))))
         (fiber (if (host-context-p ctx)
                    (context-fiber scoped)
                    (context-fiber-of-foreign scoped))))
    (setf (gethash scoped *scope-tags*) key)
    (%set-auto-isolate scoped auto-isolate)
    (%make-scope scoped fiber)))

(defun context-fiber-of-foreign (context)
  "The fiber of a foreign CONTEXT."
  (%foreign-call context "CONTEXT-FIBER" context))

(defun scope-raw-dispose (scope)
  "Dispose SCOPE's registrations through the exact disposer.

Used when nesting the scope in an ordered composite effect, where the scope must
be torn down at its own position rather than with its owner."
  (%fiber-dispose* (scope-fiber scope)))

(defun scope-dispose (scope)
  "Dispose every scope-owned registration.

Idempotent, and the same operation RAW-DISPOSE performs: the original's
quiescence promise exists to let racing callers await one teardown, and a
synchronous teardown has nothing to share."
  (%fiber-dispose* (scope-fiber scope)))

;;; ---------------------------------------------------------------------------
;;; Routing
;;; ---------------------------------------------------------------------------

(defgeneric scope-base-admits-p (base listener-ctx)
  (:documentation
   "Return T when BASE's own filter admits LISTENER-CTX.

The original reads a symbol-keyed filter property off the receiver object and
calls it with that object as `this'.  Here BASE is the generic function's
receiver, which is the same relation: a context contributes its filter, a
service contributes its isolation predicate, and anything else admits every
listener.")
  (:method (base listener-ctx)
    (cond
      ((%foreign-context-p base)
       (let ((filter (%context-filter* base)))
         (or (null filter) (funcall filter listener-ctx))))
      ((%foreign-service-p base)
       (%foreign-call base "SERVICE-FILTER" base listener-ctx))
      (t t)))
  (:method ((base host-context) listener-ctx)
    (let ((filter (context-filter base)))
      (or (null filter) (funcall filter listener-ctx))))
  (:method ((base service) listener-ctx)
    (declare (ignore base listener-ctx))
    ;; The native service protocol carries no per-service isolation predicate;
    ;; a native service's registrations are owned by its context's fiber.
    t))

(defun %carrier-admits-p (base key listener-ctx)
  "Decide whether LISTENER-CTX may hear an event routed to KEY.

An untagged listener is admitted globally.  A tagged one is admitted when its
tag is KEY or any ancestor of KEY, so events flow up the chain and never down.
BASE's own filter has to admit it first."
  (and (scope-base-admits-p base listener-ctx)
       (let ((tag (scope-of listener-ctx)))
         (or (null tag)
             (loop for cursor = key then (scope-parent-of cursor)
                   while cursor
                   thereis (eq cursor tag))))))

(defun scope-target (ctx base key)
  "Build the context an event for KEY is dispatched through.

CTX is the dispatching context, BASE the subject or service whose existing
filter is preserved, and KEY the routed scope identity, or NIL for an unscoped
subject.  The answer is a child of CTX carrying the admission filter, which is
what the original's opaque receiver stands in for: the host event bus filters
listeners through the context it is asked to dispatch from."
  (let ((carrier (%context-extend-filter
                  ctx
                  (lambda (listener-ctx)
                    (%carrier-admits-p base key listener-ctx)))))
    (setf (gethash carrier *carrier-keys*) key)
    carrier))

(defun is-scope-carrier (value)
  "Return T when VALUE was built by SCOPE-TARGET."
  (and (or (host-context-p value) (%foreign-context-p value))
       (nth-value 1 (gethash value *carrier-keys*))))

(defun carrier-key-of (value)
  "VALUE's routing key, or NIL for an unkeyed or non-carrier value."
  (and (is-scope-carrier value)
       (gethash value *carrier-keys*)))
