;;;; reflect.lisp --- service resolution, accessors, and mixins
;;;;
;;;; Port of vendor/cordis/src/reflect.ts, minus the Proxy handler and the
;;;; traceable wrapper.  In the original, reading `ctx.foo` runs the trap, and
;;;; the returned traceable proxy rebinds `this.ctx` inside service methods so
;;;; that isolation scopes and intercept config resolve against the caller.
;;;; Here every entry point takes the reading context explicitly, which is what
;;;; the rebinding achieved.

(in-package #:cordis)

(defclass reflect-service ()
  ((ctx :initarg :ctx :accessor reflect-ctx)
   (store :initform (make-hash-table :test 'eq) :accessor reflect-store)
   (props :initform (make-hash-table :test 'equal) :accessor reflect-props))
  (:documentation
   "Reflection layer installed as `ctx.reflect`.

STORE maps an isolation label to the implementation registered under it.  PROPS
records which names have been declared, and whether as a service or an
accessor."))

(defmethod print-object ((service reflect-service) stream)
  "Print SERVICE as the number of names it has seen declared.

STORE is keyed by isolation label, so its size counts one name once per scope
that resolves it; PROPS counts declared names instead."
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d name~:p" (hash-table-count (reflect-props service)))))

(defun make-reflect-service (ctx)
  "Create the root reflection service for CTX.

The TypeScript constructor also registers mixins that expose `ctx.get`,
`ctx.on`, `ctx.plugin`, and friends directly on the context.  This port exposes
those as CONTEXT-* functions instead, so there is nothing to install here."
  (make-instance 'reflect-service :ctx ctx))

;;; ---------------------------------------------------------------------------
;;; Lookup
;;; ---------------------------------------------------------------------------

(defun reflect-get-impl (reflect ctx name &key (strict t))
  "Return the implementation record for NAME as resolved from CTX.

STRICT restricts the result to implementations whose providing fiber is
currently active."
  (let* ((key (context-isolate-label ctx name))
         (impl (and key (gethash key (reflect-store reflect)))))
    (when (null impl)
      (return-from reflect-get-impl nil))
    (when (and strict (not (eq (fiber-state (impl-fiber impl)) :active)))
      (return-from reflect-get-impl nil))
    impl))

(defun reflect-get (reflect ctx name &key (strict t))
  "Return the value of service NAME as resolved from CTX, or NIL."
  (let ((impl (reflect-get-impl reflect ctx name :strict strict)))
    (and impl (impl-value impl))))

(defun reflect-set (reflect ctx name value)
  "Overwrite the value of a provided service.

Signals when NAME was never provided, or was provided by another fiber."
  (let* ((key (context-isolate-label ctx name))
         (impl (and key (gethash key (reflect-store reflect)))))
    (unless impl
      (error 'cannot-set-error :name name))
    (unless (eq (impl-fiber impl) (context-fiber ctx))
      (error 'cannot-set-error :name name :reason "in multiple fibers"))
    (setf (impl-value impl) value)
    t))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun reflect-provide (reflect ctx name value &optional check)
  "Register VALUE as service NAME, owned by CTX's fiber.

Returns a disposer that unregisters the service, wakes dependents, and then
drops the provider's own cached record — in that order, so the provider can
still read itself while dependents unload.

CHECK, when supplied, is called with the reading context to decide whether
dependents may load against the service; it stands in for the original's
`Service.check` symbol-keyed method, whose `this` is rebound to that context."
  (let ((fiber (context-fiber ctx)))
    (fiber-effect
     fiber
     (lambda ()
       (let ((prop (gethash name (reflect-props reflect))))
         (when (and prop (not (eq (prop-kind prop) :service)))
           (error 'duplicate-property-error :name name :kind (prop-kind prop))))
       (setf (gethash name (reflect-props reflect)) (make-prop :kind :service))
       ;; The global label for a service name lives on the root context, so an
       ;; unisolated name resolves the same way from every scope.
       (let ((root (context-root ctx)))
         ;; An agent scope asks for its provided services to be private to that
         ;; agent by default.  Claim a label on THIS context before the root label
         ;; is consulted, so two agents' providers cannot collide.
         (when (and (context-auto-isolate-p ctx) (not (eq ctx root)))
           (unless (gethash name (context-isolate-table ctx))
             (setf (gethash name (context-isolate-table ctx))
                   (gensym (string name)))))
         (unless (gethash name (context-isolate-table root))
           (setf (gethash name (context-isolate-table root))
                 (gensym (string name))))
         ;; A provider outside the root realm that ends up on the root label is
         ;; visible to every scope.  That is sometimes intentional, but for an
         ;; agent-scoped plugin it is the "second agent's provider is silently
         ;; FAILED" trap: say so instead of letting the duplicate-service error
         ;; be the only clue.  The preset mount's leaked-services check is the
         ;; hard refusal; this is the diagnostic for plugins mounted elsewhere.
         (when (and (not (eq ctx root))
                    (eq (context-isolate-label ctx name)
                        (gethash name (context-isolate-table root))))
           (ignore-errors
            (logger-warn (context-logger-service ctx)
                         "service ~a is provided from a non-root scope without an isolate realm; it is visible to every scope"
                         name))))
       (let* ((key (context-isolate-label ctx name))
              (existing (gethash key (reflect-store reflect))))
         (when existing
           (error 'duplicate-service-error :name name
                                           :provider (fiber-name (impl-fiber existing))))
         (let ((impl (make-impl :name name :value value :fiber fiber :check check)))
           (setf (gethash key (reflect-store reflect)) impl)
           ;; The provider's own published store is where a descendant's read of
           ;; an undeclared name finds it: the walk reads FIBER-STORE, not the
           ;; dependency cache.  FIBER-STORE is the fiber's live table once it is
           ;; loading or active, which is the only state a provide can run in.
           (when (fiber-store fiber)
             (setf (gethash name (fiber-store fiber)) impl))
           (when (eq (fiber-state fiber) :active)
             (reflect-notify reflect ctx (list name)))
           (lambda ()
             (remhash key (reflect-store reflect))
             (reflect-notify reflect ctx (list name))
             (when (fiber-store fiber)
               (remhash name (fiber-store fiber)))
             nil))))
     (format nil "ctx.provide(~s)" name))))

(defun reflect-accessor (reflect ctx name getter &optional setter)
  "Define computed context property NAME backed by GETTER and SETTER.

Returns a disposer removing the accessor."
  (fiber-effect
   (context-fiber ctx)
   (lambda ()
     (let ((prop (gethash name (reflect-props reflect))))
       (when prop
         (error 'duplicate-property-error :name name :kind (prop-kind prop))))
     (setf (gethash name (reflect-props reflect))
           (make-prop :kind :accessor :getter getter :setter setter))
     (lambda ()
       (remhash name (reflect-props reflect))
       nil))
   (format nil "ctx.accessor(~s)" name)))

(defun mixin-pairs (keys)
  "Normalize KEYS into (MEMBER . CONTEXT-NAME) pairs."
  (mapcar (lambda (key)
            (if (consp key)
                (cons (car key) (cdr key))
                (cons key key)))
          keys))

(defun reflect-mixin (reflect ctx source keys)
  "Expose selected members of the service named SOURCE as context properties.

Returns a disposer removing every accessor it created.

A member that is a function is returned wrapped so that the reading context is
passed to it first.  That is what the original's `value.bind(mixin)` achieves: a
mixed-in method reads its caller's context, not the context the service was created
for.  A member that is not a function is returned as it stands."
  (fiber-effect
   (context-fiber ctx)
   (lambda ()
     (let ((disposers '()))
       (dolist (pair (mixin-pairs keys))
         (push (reflect-accessor
                reflect ctx (cdr pair)
                (lambda (target)
                  (let ((object (context-get target source)))
                    (and object
                         (let ((member (service-member object (car pair))))
                           (if (functionp member)
                               (lambda (&rest arguments)
                                 (apply member target arguments))
                               member)))))
                nil)
               disposers))
       (nreverse disposers)))
   (format nil "ctx.mixin(~s)" source)))

;;; ---------------------------------------------------------------------------
;;; Notification
;;; ---------------------------------------------------------------------------

(defun reflect-notify (reflect ctx names &optional filter)
  "Re-evaluate every fiber that requires one of NAMES.

CTX is the context whose isolation scope defines the default FILTER.  Returns
the fibers whose dependency state was refreshed."
  (let* ((registry (context-registry ctx))
         (filter (or filter
                     (lambda (target name)
                       (equal (context-isolate-label target name)
                              (context-isolate-label ctx name)))))
         (fibers '()))
    (dolist (runtime (registry-values registry))
      (dolist (fiber (dl-values (plugin-runtime-fibers runtime)))
        (let ((updated nil))
          (loop for name in names
                when (and (hash-has-key-p (fiber-inject fiber) name)
                          (funcall filter (fiber-ctx fiber) name))
                  do (setf updated t)
                     (fiber-check-impl fiber name))
          (when updated
            (fiber-refresh fiber)
            (push fiber fibers)))))
    ;; Announce the change in each affected isolation scope.  The filter is
    ;; carried on a derived context so `internal/service` listeners registered
    ;; with the matching scope observe it.
    (dolist (name names)
      (context-emit (context-extend ctx :filter (lambda (target)
                                                  (funcall filter target name)))
                    'internal/service name
                    (let ((impl (reflect-get-impl reflect ctx name :strict nil)))
                      (and impl (impl-value impl)))))
    (nreverse fibers)))
