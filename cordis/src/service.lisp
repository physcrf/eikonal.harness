;;;; service.lisp --- service base class and intercept config resolution
;;;;
;;;; Port of vendor/cordis/src/service.ts.
;;;;
;;;; The original returns a callable proxy from the constructor for services
;;;; that define `[symbols.invoke]` (only the logger in the core), and rebinds
;;;; `this.ctx` to the caller through a traceable proxy so intercept config
;;;; resolves per caller.  Here a service is a plain CLOS object that registers
;;;; itself on construction, and intercept config is resolved by passing the
;;;; reading context to SERVICE-RESOLVE-CONFIG.

(in-package #:cordis)

(defclass service ()
  ;; The three framework-owned slots carry a `%` marker because CLOS merges
  ;; slots by EQ on the slot name, and a subclass is expanded in its own
  ;; package.  A plugin author writing `(defservice foo (service) ((name ...)))`
  ;; interns NAME in *their* package, so without the marker the class silently
  ;; ends up with two slots that print identically: the framework initializes
  ;; its own and the author's keeps its :initform, with no error and no warning.
  ;; SERVICE-NAME would then answer one value while the author's slot holds
  ;; another.  Marking the framework's slots makes that collision unreachable
  ;; for the natural spellings.
  ((%ctx :initarg :ctx :initform nil :accessor service-ctx)
   (%name :initarg :name :initform nil :accessor service-name)
   (%config :initarg :config :initform nil :accessor service-config))
  (:documentation
   "Base class for services that expose a named API on a context.

Subclasses are constructed with :CTX and optionally :NAME and :CONFIG.  The
instance registers itself under NAME as soon as it is initialized and is
unregistered automatically with the owning fiber."))

(defun plugin-spec-for-class (class)
  "The registered plugin metadata for CLASS, if any."
  (let ((name (class-name class)))
    (and name (gethash name *plugins*))))

(defun plugin-inject-for (class)
  "Declared INJECT for the plugin class CLASS."
  (let ((spec (plugin-spec-for-class class)))
    (and spec (plugin-spec-inject spec))))

(defun plugin-provide-for (class)
  "Declared service name provided by the plugin class CLASS."
  (let ((spec (plugin-spec-for-class class)))
    (and spec (plugin-spec-provide spec))))

(defun plugin-config-for (class)
  "Declared configuration validator of the plugin class CLASS."
  (let ((spec (plugin-spec-for-class class)))
    (and spec (plugin-spec-config spec))))

(defun plugin-name-for (class)
  "Declared display name of the plugin class CLASS."
  (let ((spec (plugin-spec-for-class class)))
    (and spec (plugin-spec-name spec))))

(defmethod print-object ((service service) stream)
  "Print SERVICE as its implementing class, plus two optional parts.

The registered name appears only when it differs from the class name, which is
what a :PROVIDE override makes it do, and the owner's fiber uid appears once the
service is wired.  The name is NIL until INITIALIZE-INSTANCE :AFTER derives it and
the context slot is unbound until then, so neither part is assumed."
  (print-unreadable-object (service stream :type t :identity t)
    (let ((fiber (and (slot-boundp service '%ctx)
                      (context-fiber (service-ctx service))))
          (name (service-name service)))
      (when (and name (not (eq name (class-name (class-of service)))))
        (format stream "~a " name))
      (when fiber
        (format stream "#~a" (fiber-uid fiber))))))

(defgeneric service-available-p (service ctx)
  (:documentation
   "Return T when SERVICE may satisfy a dependent reading from CTX.

The original expresses this as the `Service.check` symbol-keyed method, bound
to the service instance.  Returning a predicate from a generic function is the
Common Lisp equivalent, and CTX is the reading context the original rebinds
`this` to, which is what a service resolves its own intercept config against.")
  (:method ((service service) ctx)
    (declare (ignore ctx))
    t))

(defmethod initialize-instance :after ((service service) &key &allow-other-keys)
  "Register SERVICE under its name, owned by the constructing fiber."
  (let* ((class (class-of service))
         (name (or (service-name service)
                   (plugin-provide-for class)
                   (plugin-name-for class)
                   (hyphenate (class-name class)))))
    (setf (service-name service) name)
    (context-provide (service-ctx service) name service
                     (lambda (ctx) (service-available-p service ctx)))))

(defgeneric service-merge-config (service configs)
  (:documentation
   "Merge CONFIGS into a single value for SERVICE.

The default shallow-merges plists, matching the original's `Object.assign`
fallback.  Override it when the service declares a merge, the way the original
consults `Config.merge`.")
  (:method ((service service) configs)
    (plist-merge configs)))

(defun %intercept-configs (ctx name)
  "Intercept config values declared for NAME along CTX's parent chain.

Returned lowest precedence first: an entry nearer the root is pushed first, so
the result is already in the order SERVICE-MERGE-CONFIG expects."
  (let ((configs '()))
    (loop for current = ctx then (context-parent current)
          while current
          do (let ((table (context-intercept-table current)))
               (when table
                 (multiple-value-bind (value present) (gethash name table)
                   (when present (push value configs))))))
    configs))

(defgeneric service-resolve-config (service ctx &optional base head)
  (:documentation
   "Merge the intercept config for SERVICE as seen from CTX.

CTX is the reading context, which is what makes per-plugin intercept config
work: entries declared nearer the root apply first, BASE is prepended with the
lowest precedence, and HEAD is appended with the highest.

A generic function rather than a plain one because not every built-in service
is a SERVICE.  The original keeps this on the Service prototype, so
LoggerService, which extends nothing, cannot reach it and walks the chain again
by hand.  Here the logging service specialises this generic instead.")
  (:method ((service service) ctx &optional base head)
    (let ((configs (%intercept-configs ctx (service-name service))))
      (when base (push base configs))
      (when head (setf configs (append configs (list head))))
      (service-merge-config service configs))))

(defun service-filter (service ctx)
  "Return T when CTX shares SERVICE's isolation scope for its own name.

Used as the listener filter for `internal/service`: a service event only reaches
listeners whose scope resolves that name the same way."
  (equal (context-isolate-label ctx (service-name service))
         (context-isolate-label (service-ctx service) (service-name service))))

;;; ---------------------------------------------------------------------------
;;; Instance extension and member access
;;; ---------------------------------------------------------------------------

(defun %resolve-slot-name (class key)
  "Resolve KEY to the name of a slot of CLASS.

An exact symbol match wins, which is how a caller reaches a slot it declared
itself.  Failing that, KEY is matched by name against the framework-owned slots
with their `%` marker ignored, then against the remaining slot names.

The `%`-ignoring pass comes first on purpose: this fallback exists so a caller
in another package can name an inherited slot such as SERVICE's own CONFIG
without importing the symbol that declared it, and when a subclass happens to
declare its own CONFIG the bare name should still mean the framework's."
  (let ((slots (%class-slots class)))
    (flet ((slot-name (slot) (symbol-name (%slot-definition-name slot)))
           (unmarked (slot)
             (let ((name (symbol-name (%slot-definition-name slot))))
               (if (char= (char name 0) #\%) (subseq name 1) name))))
      (or (find key slots :key #'%slot-definition-name :test #'eq)
          (find (symbol-name key) slots :key #'unmarked :test #'string=)
          (find (symbol-name key) slots :key #'slot-name :test #'string=)
          (error 'cannot-get-error
                 :name key
                 :reason (format nil "which no slot of ~s provides"
                                 (class-name class)))))))

(defun service-extend (service &rest props)
  "Return a shallow copy of SERVICE with PROPS applied.

PROPS is a plist whose keys name slots of SERVICE's class.  The original returns
`Object.assign(Object.create(this), props)`; a slot-wise copy is the CLOS
equivalent.  The copy is not registered as a service."
  (let ((copy (allocate-instance (class-of service))))
    (dolist (slot (%class-slots (class-of service)))
      (let ((name (%slot-definition-name slot)))
        (when (slot-boundp service name)
          (setf (slot-value copy name) (slot-value service name)))))
    (loop for (key value) on props by #'cddr
          do (setf (slot-value copy (%slot-definition-name
                                     (%resolve-slot-name (class-of service) key)))
                   value))
    copy))

(defun %no-member (key object)
  "Signal the property failure for a member KEY that OBJECT does not carry.

Reaching here means the name is not declared at all, which is the same
`cannot-get` the context property layer reports for an undeclared name."
  (error 'cannot-get-error :name key
                           :reason (format nil "on ~s" object)))

(defgeneric service-member (object key)
  (:documentation
   "Read the member KEY of OBJECT.

Backs CONTEXT-MIXIN, which the original implements with `Reflect.get(service,
key)`.  Plain hash tables and standard objects are supported; services that
expose computed members add their own method.")
  (:method ((object hash-table) key)
    (multiple-value-bind (value present) (gethash key object)
      (if present
          value
          (%no-member key object))))
  (:method ((object standard-object) key)
    (let ((name (%slot-definition-name
                 (%resolve-slot-name (class-of object) key))))
      ;; Only an unbound slot means "the member is not there".  A blanket catch
      ;; would also swallow whatever else SLOT-VALUE can signal and report it as
      ;; a missing member.
      (handler-case (slot-value object name)
        (unbound-slot () (%no-member key object)))))
  (:method (object key)
    (%no-member key object)))
