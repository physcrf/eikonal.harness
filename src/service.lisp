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
  ((ctx :initarg :ctx :initform nil :accessor service-ctx)
   (name :initarg :name :initform nil :accessor service-name)
   (config :initarg :config :initform nil :accessor service-config))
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

(defun plugin-name-for (class)
  "Declared display name of the plugin class CLASS."
  (let ((spec (plugin-spec-for-class class)))
    (and spec (plugin-spec-name spec))))

(defgeneric service-available-p (service)
  (:documentation
   "Return T when SERVICE may satisfy its dependents.

The original expresses this as the `Service.check` symbol-keyed method, bound
to the service instance.  Returning a predicate from a generic function is the
Common Lisp equivalent.")
  (:method ((service service)) t))

(defmethod initialize-instance :after ((service service) &key &allow-other-keys)
  "Register SERVICE under its name, owned by the constructing fiber."
  (let* ((class (class-of service))
         (name (or (service-name service)
                   (plugin-provide-for class)
                   (plugin-name-for class)
                   (hyphenate (class-name class)))))
    (setf (service-name service) name)
    (context-provide (service-ctx service) name service
                     (lambda () (service-available-p service)))))

(defgeneric service-merge-config (service configs)
  (:documentation
   "Merge CONFIGS into a single value for SERVICE.

The default shallow-merges plists, matching the original's `Object.assign`
fallback.  Override it when the service declares a merge, the way the original
consults `Config.merge`.")
  (:method ((service service) configs)
    (plist-merge configs)))

(defun service-resolve-config (service ctx &optional base head)
  "Merge the intercept config for SERVICE as seen from CTX.

CTX is the reading context, which is what makes per-plugin intercept config
work: entries declared nearer the root apply first, BASE is prepended with the
lowest precedence, and HEAD is appended with the highest."
  (let ((name (service-name service))
        (configs '()))
    (loop for current = ctx then (context-parent current)
          while current
          do (let ((table (context-intercept-table current)))
               (when table
                 (multiple-value-bind (value present) (gethash name table)
                   (when present (push value configs))))))
    (when base (push base configs))
    (when head (setf configs (append configs (list head))))
    (service-merge-config service configs)))

(defun service-filter (service ctx)
  "Return T when CTX shares SERVICE's isolation scope for its own name.

Used as the listener filter for `internal/service`: a service event only reaches
listeners whose scope resolves that name the same way."
  (equal (context-isolate-label ctx (service-name service))
         (context-isolate-label (service-ctx service) (service-name service))))

;;; ---------------------------------------------------------------------------
;;; Instance extension and member access
;;; ---------------------------------------------------------------------------

(defun %class-slots (class)
  "Slots of CLASS.  SBCL's MOP is used; other implementations must supply one."
  #+sbcl (sb-mop:class-slots class)
  #-sbcl (error "service-extend requires a MOP, which this implementation lacks"))

(defun %slot-definition-name (slot)
  "Name of SLOT, a slot definition object."
  #+sbcl (sb-mop:slot-definition-name slot)
  #-sbcl (error "service-extend requires a MOP, which this implementation lacks"))

(defun %resolve-slot-name (class key)
  "Resolve KEY to the name of a slot of CLASS.

An exact symbol match wins.  Otherwise the first slot whose name matches KEY by
name wins, so a caller can name an inherited slot such as SERVICE's own CONFIG
without importing the symbol from the package that declared it."
  (let ((slots (%class-slots class)))
    (or (find key slots :key #'%slot-definition-name :test #'eq)
        (find (symbol-name key) slots
              :key (lambda (slot) (symbol-name (%slot-definition-name slot)))
              :test #'string=)
        (error "no slot named ~s on ~s" key (class-name class)))))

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
          (error "no member ~s on ~s" key object))))
  (:method ((object standard-object) key)
    (let ((name (%slot-definition-name
                 (%resolve-slot-name (class-of object) key))))
      (handler-case (slot-value object name)
        (error () (error "no member ~s on ~s" key object)))))
  (:method (object key)
    (error "no member ~s on ~s" key object)))