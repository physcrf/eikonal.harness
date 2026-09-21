;;;; index.lisp --- scope identity, the parent chain, and event carriers
;;;;
;;;; Port of packages/core/scope/src/index.ts.
;;;;
;;;; Differences from the original:
;;;;
;;;; * A scope tag is recorded in a weak table keyed by context, and SCOPE-OF
;;;;   walks the parent chain for it, where the original writes a symbol-keyed
;;;;   own property and reads it through the prototype chain.  Both resolve the
;;;;   nearest tag, so a derived context inherits its ancestor's scope.
;;;; * A carrier is a context derived from the dispatching context, not an
;;;;   opaque receiver object.  A Common Lisp listener has no `this', so the
;;;;   event bus reads the admission filter off the dispatching context itself
;;;;   (see events.lisp); SCOPE-TARGET therefore takes that context as well as
;;;;   the subject.  One consequence: a scope-tagged `internal/dispatch'
;;;;   listener is filtered by the carrier, where the original emits that
;;;;   diagnostic without a receiver at all.
;;;; * BASE's filter is reached through the SCOPE-BASE-ADMITS-P generic
;;;;   function rather than a symbol-keyed property.  The original's
;;;;   `baseFilter.call(base, ctx)' is the same relation, since the receiver is
;;;;   the generic function's first argument.
;;;; * `Scoped<T>'s brand is a type-level device with no runtime counterpart;
;;;;   the carrier table is what distinguishes a carrier from its subject.
;;;; * CREATE-SCOPE is synchronous, because CONTEXT-PLUGIN runs the plugin body
;;;;   before it returns.  The original's "usable before the backing fiber
;;;;   activates" window does not exist here.
;;;; * DISPOSE and RAW-DISPOSE both call FIBER-DISPOSE, which is synchronous
;;;;   and idempotent, so there is no quiescence promise for racing calls to
;;;;   share.
;;;; * NIL is not a valid scope key.  The original compares keys by identity and
;;;;   its `undefined' means absence; here NIL plays that second role.

(in-package #:dsh.core.scope)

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
             (error "dsh-scope: scope parent link would form a cycle")))
  (setf (gethash key *scope-parents*) parent))

(defun bind-scope-parent (key parent)
  "Bind PARENT as KEY's enclosing scope, once.

A key that already has a parent cannot be re-bound here: there is no open
re-link path, so a scope's ancestry cannot be moved by anyone but the original
binder, who alone receives the rebind function.  That function takes the new
parent and applies the same cycle check as this bind."
  (when (nth-value 1 (gethash key *scope-parents*))
    (error "dsh-scope: scope key is already bound to a parent; re-linking requires the binding returned by the original bind"))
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
  (loop for cursor = ctx then (context-parent cursor)
        while cursor
        do (multiple-value-bind (key present) (gethash cursor *scope-tags*)
             (when present (return key)))))

;;; ---------------------------------------------------------------------------
;;; Minting
;;; ---------------------------------------------------------------------------

(defstruct (scope (:constructor %make-scope (ctx fiber)))
  "A minted registration scope and its disposal boundary.

CTX is the context scope-owned registrations are made through, and FIBER the
backing plugin fiber that owns them."
  (ctx nil)
  (fiber nil))

(defun %scope-plugin (ctx config)
  "The no-op plugin every scope is mounted as.

One function object is shared by every scope, so all of them extend a single
plugin runtime record, exactly as the original's module-level `scope()' does."
  (declare (ignore ctx config))
  nil)

(defun create-scope (ctx key &key parent)
  "Mint a scope under CTX, answering its SCOPE record.

KEY is the opaque identity used for listener routing; PARENT, when supplied,
becomes KEY's enclosing scope.  The scoped context inherits the minting
context's dependency API and owns every registration made through it."
  (when parent (bind-scope-parent key parent))
  (let* ((fiber (context-plugin ctx #'%scope-plugin))
         (scoped (context-extend (fiber-ctx fiber))))
    (setf (gethash scoped *scope-tags*) key)
    (%make-scope scoped fiber)))

(defun scope-raw-dispose (scope)
  "Dispose SCOPE's registrations through the exact Cordis disposer.

Used when nesting the scope in an ordered composite effect, where the scope must
be torn down at its own position rather than with its owner."
  (fiber-dispose (scope-fiber scope)))

(defun scope-dispose (scope)
  "Dispose every scope-owned registration.

Idempotent, and the same operation RAW-DISPOSE performs: the original's
quiescence promise exists to let racing callers await one teardown, and a
synchronous teardown has nothing to share."
  (fiber-dispose (scope-fiber scope)))

;;; ---------------------------------------------------------------------------
;;; Routing
;;; ---------------------------------------------------------------------------

(defgeneric scope-base-admits-p (base listener-ctx)
  (:documentation
   "Return T when BASE's own Cordis filter admits LISTENER-CTX.

The original reads a symbol-keyed filter property off the receiver object and
calls it with that object as `this'.  Here BASE is the generic function's
receiver, which is the same relation: a context contributes its filter, a
service contributes SERVICE-FILTER, and anything else admits every listener.")
  (:method (base listener-ctx)
    (declare (ignore base listener-ctx))
    t)
  (:method ((base context) listener-ctx)
    (let ((filter (context-filter base)))
      (or (null filter) (funcall filter listener-ctx))))
  (:method ((base service) listener-ctx)
    (service-filter base listener-ctx)))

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
what the original's opaque receiver stands in for: the event bus filters
listeners through the context it is asked to dispatch from."
  (let ((carrier (context-extend
                  ctx
                  :filter (lambda (listener-ctx)
                            (%carrier-admits-p base key listener-ctx)))))
    (setf (gethash carrier *carrier-keys*) key)
    carrier))

(defun is-scope-carrier (value)
  "Return T when VALUE was built by SCOPE-TARGET."
  (and (context-p value)
       (nth-value 1 (gethash value *carrier-keys*))))

(defun carrier-key-of (value)
  "VALUE's routing key, or NIL for an unkeyed or non-carrier value."
  (and (is-scope-carrier value)
       (gethash value *carrier-keys*)))
