;;;; registry.lisp --- plugin registry, plugin shapes, and dependency injection
;;;;
;;;; Port of vendor/cordis/src/registry.ts.
;;;;
;;;; The original attaches plugin metadata to JavaScript functions
;;;; (`Object.assign(fn, { inject: [...] })`).  Common Lisp functions cannot
;;;; carry properties, so DEFPLUGIN / DEFSERVICE register the metadata under the
;;;; plugin's name symbol and CONTEXT-PLUGIN accepts those names alongside raw
;;;; functions, classes, and object plugins.
;;;;
;;;; `Inject.resolve` normalizes two declaration forms.  JavaScript tells them
;;;; apart with `Array.isArray`; two Common Lisp lists cannot be distinguished
;;;; that way, so the map form is an alist.
;;;;
;;;; The `@Inject` decorator is not ported.  It is TypeScript decorator
;;;; machinery for declaring dependencies on a class or delaying a class method
;;;; until a service exists; here the first role is DEFPLUGIN / DEFSERVICE's
;;;; `:inject`, and the second has no CLOS counterpart because services are read
;;;; with CONTEXT-GET rather than injected into fields.

(in-package #:cordis)

(defclass plugin-runtime ()
  ((name :initarg :name :initform nil :accessor plugin-runtime-name)
   (callback :initarg :callback :accessor plugin-runtime-callback)
   (config :initarg :config :initform nil :accessor plugin-runtime-config)
   (invoke :initarg :invoke :accessor plugin-runtime-invoke)
   (fibers :initform (make-disposable-list) :accessor plugin-runtime-fibers))
  (:documentation
   "Mutable record shared by all fibers of one plugin callback."))

(defun make-plugin-runtime (&key name callback config invoke)
  "Create a plugin runtime record."
  (make-instance 'plugin-runtime :name name :callback callback
                                 :config config :invoke invoke))

(defmethod print-object ((runtime plugin-runtime) stream)
  "Print RUNTIME as its name and how many fibers it is currently loading."
  (print-unreadable-object (runtime stream :type t :identity t)
    (format stream "~@[~a ~]~d fiber~:p"
            (plugin-runtime-name runtime)
            (dl-length (plugin-runtime-fibers runtime)))))

(defclass object-plugin ()
  ()
  (:documentation
   "Mixin for object plugins.

Subclasses define PLUGIN-APPLY.  The original accepts any object with an
`apply` method; a mixin class is the Common Lisp equivalent of that structural
test."))

(defgeneric plugin-apply (plugin ctx config)
  (:documentation "Body of an object plugin."))

(defclass registry-service ()
  ((ctx :initarg :ctx :accessor registry-ctx)
   (counter :initform 0 :accessor registry-counter)
   ;; A plugin fiber can be created from two agents' first activation at once,
   ;; so the uid allocator is the registry's one shared counter that must not
   ;; hand the same number twice.
   (counter-lock :initform (sb-thread:make-mutex :name "cordis registry counter")
                 :reader registry-counter-lock)
   (internal :initform (make-hash-table :test 'eq) :accessor registry-internal))
  (:documentation
   "Plugin registry installed as `ctx.registry`.

INTERNAL maps a plugin's executable callback to its runtime record."))

(defun make-registry-service (ctx)
  "Create the plugin registry for CTX."
  (make-instance 'registry-service :ctx ctx))

(defmethod print-object ((service registry-service) stream)
  "Print SERVICE as the number of plugin callbacks it has registered."
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d plugin~:p" (hash-table-count (registry-internal service)))))

;;; ---------------------------------------------------------------------------
;;; Plugin metadata table
;;; ---------------------------------------------------------------------------

(defun register-plugin (name spec)
  "Register plugin metadata SPEC under the symbol NAME."
  (setf (gethash name *plugins*) spec)
  spec)

(defun lookup-plugin (name)
  "Registered plugin metadata for the symbol NAME, if any."
  (gethash name *plugins*))

(defun find-plugin-by-name (name)
  "Return (VALUES PLUGIN MATCHES) for the registrations matching NAME.

Matching is by hyphenated name rather than by symbol identity, because a caller
reading a name out of a configuration file interns a symbol of its own, which is
never the symbol DEFPLUGIN registered.  NAME may be a string or a symbol, and it
is normalized the same way a registration's name was.

MATCHES reports how many registrations matched, so a caller can report an
ambiguous name instead of silently taking whichever the table yielded last."
  (let ((normalized (hyphenate name))
        (found nil)
        (matches 0))
    (maphash (lambda (symbol spec)
               (declare (ignore symbol))
               (let ((registered (plugin-spec-name spec)))
                 (when (and registered (string= registered normalized))
                   (setf found spec)
                   (incf matches))))
             *plugins*)
    (values found matches)))

(defun plugin-intercept-for (class)
  "Declared INTERCEPT map of the plugin class CLASS."
  (let ((spec (plugin-spec-for-class class)))
    (and spec (plugin-spec-intercept spec))))

;;; ---------------------------------------------------------------------------
;;; Shape normalization
;;; ---------------------------------------------------------------------------

(defun registry-resolve (registry plugin)
  "Resolve a supported plugin shape to its metadata record.

Accepts a metadata record, a symbol naming a registered plugin, a symbol naming
a class or a global function, a function, a CLOS class, or an OBJECT-PLUGIN.
Returns NIL when PLUGIN is not a supported shape.

The original asks the same questions with `typeof` and `instanceof`.  TRIVIA's
MATCH keeps the dispatch shaped like the answer: one clause per shape, in the
order the shapes are tested.

The clause predicate is spelled with TRIVIA's GUARD rather than its TYPE
pattern: `type` is interned in TRIVIA.LEVEL2.IMPL, which is not exported, so
the TYPE pattern is only reachable by depending on TRIVIA's internals."
  (declare (ignore registry))
  (flet ((class-spec (class)
           (make-plugin-spec :name (hyphenate (class-name class))
                             :callback class
                             :invoke (let ((resolved class))
                                       (lambda (ctx config)
                                         (make-instance resolved :ctx ctx :config config)))
                             :provide (plugin-provide-for class)
                             :inject (plugin-inject-for class)
                             :intercept (plugin-intercept-for class))))
    (trivia:match plugin
      ((trivia:guard p (typep p 'plugin-spec)) p)

      ((trivia:guard p (symbolp p))
       (or (lookup-plugin plugin)
           (let ((class (find-class plugin nil)))
             (cond
               (class (class-spec class))
               ((fboundp plugin)
                (let ((callback (symbol-function plugin)))
                  (make-plugin-spec :name (hyphenate plugin)
                                    :callback callback
                                    :invoke callback)))
               (t nil)))))

      ((trivia:guard p (functionp p))
       (make-plugin-spec :name nil :callback plugin :invoke plugin))

      ((trivia:guard p (typep p 'class)) (class-spec plugin))

      ((trivia:guard p (typep p 'object-plugin))
       (make-plugin-spec :name nil :callback plugin
                         :invoke (lambda (ctx config)
                                   (plugin-apply plugin ctx config))))

      (_ nil))))

(defun inject-resolve (inject)
  "Normalize an inject declaration into a hash of NAME -> intercept config.

Two forms are accepted.  A list of service names requests them without intercept
config; an alist maps each service name to its intercept config for this plugin
context.

  '(tools llm)                     ; requests both, no intercept config
  '((llm . (:model \"x\")) (tools . nil))

The original distinguishes the array and object forms with `Array.isArray`,
which two Common Lisp lists cannot express, so the map form is an alist."
  (let ((result (make-hash-table :test 'equal)))
    (cond
      ((null inject) result)
      ((and (listp inject)
            (every (lambda (item) (or (null item) (consp item))) inject))
       (dolist (entry inject)
         (when (consp entry)
           (setf (gethash (car entry) result) (cdr entry)))))
      ((listp inject)
       (dolist (name inject)
         (setf (gethash name result) nil)))
      (t (error 'invalid-inject-error :inject inject)))
    result))

(defun resolve-config (runtime config)
  "Validate CONFIG against RUNTIME's declared validator.

The validator returns (VALUES CONFIG NIL) on success, or (VALUES NIL ISSUES)
where ISSUES is a list of (MESSAGE PATH) pairs.  Validation is synchronous by
construction; the original rejects async validators too."
  (let ((validator (plugin-runtime-config runtime)))
    (if (null validator)
        config
        (multiple-value-bind (value issues) (funcall validator config)
          (if issues
              (error 'validation-error :issues issues)
              value)))))

;;; ---------------------------------------------------------------------------
;;; Registry surface
;;; ---------------------------------------------------------------------------

(defun registry-next-uid (registry)
  "Allocate the next fiber uid."
  (sb-thread:with-mutex ((registry-counter-lock registry))
    (incf (registry-counter registry))))

(defun registry-size (registry)
  "Number of registered plugin runtimes."
  (hash-table-count (registry-internal registry)))

(defun registry-get (registry plugin)
  "Runtime record for PLUGIN, or NIL."
  (let ((spec (registry-resolve registry plugin)))
    (and spec (gethash (plugin-spec-callback spec) (registry-internal registry)))))

(defun registry-has (registry plugin)
  "Return T when PLUGIN has a registered runtime."
  (let ((spec (registry-resolve registry plugin)))
    (and spec
         (gethash (plugin-spec-callback spec) (registry-internal registry))
         t)))

(defun registry-delete (registry plugin)
  "Dispose every running fiber of PLUGIN and drop its runtime record."
  (let* ((spec (registry-resolve registry plugin))
         (key (and spec (plugin-spec-callback spec)))
         (runtime (and key (gethash key (registry-internal registry)))))
    (when runtime
      (remhash key (registry-internal registry))
      (dolist (fiber (dl-values (plugin-runtime-fibers runtime)))
        (fiber-dispose fiber))
      runtime)))

(defun registry-keys (registry)
  "Registered plugin callbacks."
  (alexandria:hash-table-keys (registry-internal registry)))

(defun registry-values (registry)
  "Registered plugin runtimes."
  (alexandria:hash-table-values (registry-internal registry)))

(defun registry-entries (registry)
  "Registered (CALLBACK . RUNTIME) pairs."
  (alexandria:hash-table-alist (registry-internal registry)))

(defun registry-foreach (registry function)
  "Call FUNCTION with each runtime and its identifying callback."
  (maphash (lambda (key value) (funcall function value key))
           (registry-internal registry))
  nil)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun registry-plugin (registry ctx plugin &optional config)
  "Start PLUGIN in CTX and return its fiber.

Creates or reuses the plugin's runtime record, then starts a new fiber under
CTX.  Signals INVALID-PLUGIN-ERROR for an unsupported shape and
INACTIVE-EFFECT-ERROR when CTX's fiber is already disposed."
  (let ((spec (registry-resolve registry plugin)))
    (unless spec
      (error 'invalid-plugin-error :value plugin))
    (fiber-assert-active (context-fiber ctx))
    (let* ((key (plugin-spec-callback spec))
           (runtime (or (gethash key (registry-internal registry))
                        (setf (gethash key (registry-internal registry))
                              (make-plugin-runtime
                               :name (plugin-spec-name spec)
                               :callback key
                               :config (plugin-spec-config spec)
                               :invoke (plugin-spec-invoke spec))))))
      (make-plugin-fiber ctx config (inject-resolve (plugin-spec-inject spec))
                         runtime))))

(defun registry-inject (registry ctx deps callback)
  "Run CALLBACK once the services in DEPS are available.

Equivalent to loading `{ inject: deps, apply: callback }`."
  (registry-plugin registry ctx
                   (make-plugin-spec
                    :name (if (symbolp callback) (hyphenate callback) "inject")
                    :callback callback
                    :invoke callback
                    :inject deps)
                   nil))

;;; ---------------------------------------------------------------------------
;;; Definition macros
;;; ---------------------------------------------------------------------------

(defmacro defplugin (name (&key inject config provide intercept) (ctx config-var)
                    &body body)
  "Define a function plugin NAME and register its metadata.

NAME is called as (NAME ctx config).  INJECT, CONFIG (a validator), PROVIDE,
and INTERCEPT are evaluated at load time.  Returns the plugin name, so
`(context-plugin ctx (defplugin ...))` is not needed — pass the name symbol."
  `(progn
     (defun ,name (,ctx ,config-var) ,@body)
     (register-plugin ',name
                      (make-plugin-spec :name (hyphenate ',name)
                                        :callback #',name
                                        :invoke #',name
                                        :inject ,inject
                                        :config ,config
                                        :provide ,provide
                                        :intercept ,intercept))
     ',name))

(defmacro defservice (name superclasses slots
                      &key inject provide intercept config documentation)
  "Define a class plugin NAME and register its metadata.

SUPERCLASSES must include SERVICE.  The instance is constructed with :CTX and
:CONFIG and registers itself under NAME unless PROVIDE overrides it.  Returns
the class name.

CONFIG is the validator run against a raw configuration before the instance is
constructed, the counterpart of the original's static `Config` field on a
service subclass.  DEFPLUGIN takes the same key, and a service declares its
schema the same way."
  `(progn
     (defclass ,name ,superclasses ,slots
       ,@(when documentation `((:documentation ,documentation))))
     (register-plugin
      ',name
      (make-plugin-spec :name (hyphenate ',name)
                        :callback (find-class ',name)
                        :invoke (lambda (ctx config)
                                  (make-instance ',name :ctx ctx :config config))
                        :inject ,inject
                        :config ,config
                        :provide ,(or provide `',name)
                        :intercept ,intercept))
     ',name))
;;; ---------------------------------------------------------------------------
;;; Lifecycle plugins (slice 5 V1)
;;; ---------------------------------------------------------------------------

(defclass plugin ()
  ((ctx :initarg :ctx :reader lifecycle-plugin-ctx)
   (config :initarg :config :reader lifecycle-plugin-config))
  (:documentation
   "Base class for a lifecycle plugin.

A plugin is constructed with its context and configuration, then ACTIVATE runs
once; DEACTIVATE runs when the owning fiber disposes.  This is the V1 protocol of
docs/plugins-slice-plan.md — the Cordis function plugins keep their callback
shape until V4."))

(defclass plugin-scope ()
  ((ctx :initarg :ctx :reader plugin-scope-ctx)
   (disposers :initform '() :accessor plugin-scope-disposers))
  (:documentation
   "The scope one activation owns: a LIFO stack of release thunks.

ACTIVATE adds its releases with PLUGIN-SCOPE-ADD-DISPOSER; PLUGIN-SCOPE-DISPOSE
runs them newest-first, once, and clears the stack so a second call is a no-op."))

(defmethod print-object ((scope plugin-scope) stream)
  "Print SCOPE as the number of releases it still holds."
  (print-unreadable-object (scope stream :type t :identity t)
    (format stream "~d disposer~:p" (length (plugin-scope-disposers scope)))))

(defmethod describe-object ((scope plugin-scope) stream)
  "Describe SCOPE's context and the releases it still holds."
  (format stream "~&~a~%  disposers: ~d~%"
          scope (length (plugin-scope-disposers scope))))

(defun plugin-scope-add-disposer (scope disposer)
  "Add DISPOSER to SCOPE's stack and answer DISPOSER."
  (push disposer (plugin-scope-disposers scope))
  disposer)

(defun plugin-scope-dispose (scope)
  "Run SCOPE's disposers newest-first, once.

A failing disposer does not stop the rest: every release runs, and the first
error is re-signalled after the stack is empty.  The stack is cleared before the
first call, so a disposer that re-enters DISPOSE cannot run anything twice."
  (let ((disposers (shiftf (plugin-scope-disposers scope) '()))
        (first-error nil))
    (dolist (disposer disposers)
      (handler-case (funcall disposer)
        (error (condition)
          (unless first-error (setf first-error condition)))))
    (when first-error (error first-error)))
  (values))

(defmacro with-plugin-scope ((scope) &body body)
  "Evaluate BODY, then dispose SCOPE even when BODY signals."
  `(unwind-protect (progn ,@body)
     (plugin-scope-dispose ,scope)))

(defgeneric activate (plugin scope)
  (:documentation "Start PLUGIN inside SCOPE; return its service or NIL.")
  (:method ((plugin plugin) scope)
    (declare (ignore scope))
    nil))

(defgeneric deactivate (plugin scope)
  (:documentation "Release everything ACTIVATE registered for PLUGIN.")
  (:method ((plugin plugin) scope)
    (declare (ignore scope))
    nil))

(defun activate-plugin-class (class ctx &optional config (resolved-p nil))
  "Construct and activate lifecycle plugin CLASS under CTX.

This is the ASDF-style entry: a system has been loaded, so the caller holds the
class and asks the lifecycle to run without the Cordis registry.  Ownership stays
with CTX's fiber: disposing it deactivates the plugin, withdraws its provided
service, and clears its scope.

A failing ACTIVATE offers the SKIP-PLUGIN restart: a handler that invokes it
disables the plugin and continues, and both that path and the unhandled failure
withdraw the service and dispose the scope before answering NIL or re-signalling,
so no caller observes a half-active plugin."
  (let* ((class (if (symbolp class) (find-class class) class))
         (validator (and (not resolved-p) (plugin-config-for class)))
         (config (if validator
                     (resolve-config
                      (make-plugin-runtime :name (class-name class)
                                           :callback class :invoke nil
                                           :config validator)
                      config)
                     config))
         (plugin (make-instance class :ctx ctx :config config))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (provide (plugin-provide-for class))
         (provided (when provide (context-provide ctx provide plugin))))
    (let ((activated nil) (skipped nil))
      (unwind-protect
           (progn
             (handler-bind
                 ((error (lambda (condition)
                           (signal 'plugin-activation-failed
                                   :plugin plugin :cause condition))))
               (restart-case (activate plugin scope)
                 (skip-plugin ()
                   :report "Disable this plugin and continue."
                   (setf skipped t)
                   nil)))
             (unless skipped (setf activated t)))
        (unless activated
          ;; A failed or skipped activation withdraws what it registered and
          ;; releases its scope, so the caller never observes a half-active
          ;; plugin.  Cleanup runs after the condition has been signalled.
          (unwind-protect (when provided (funcall provided))
            (plugin-scope-dispose scope))))
      (unless activated
        (return-from activate-plugin-class nil)))
    (context-effect
     ctx
     (lambda ()
       (lambda ()
         (deactivate plugin scope)
         (when provided (funcall provided))
         (plugin-scope-dispose scope))))
    plugin))

(defun register-lifecycle-plugin (name class &key inject config provide intercept)
  "Register CLASS as lifecycle plugin NAME."
  (register-plugin
   name
   (make-plugin-spec
    :name (hyphenate name)
    :callback class
    :invoke (lambda (ctx plugin-config)
              (activate-plugin-class class ctx plugin-config t))
    :inject inject
    :config config
    :provide provide
    :intercept intercept))
  name)

(defmacro defplugin-class (name superclasses slots &key inject config provide intercept)
  "Define a lifecycle plugin class NAME and register it with Cordis.

The class is constructed with :CTX and :CONFIG, ACTIVATE runs with a fresh
PLUGIN-SCOPE, and a context effect calls DEACTIVATE when the fiber disposes."
  `(progn
     (defclass ,name (,@superclasses cordis:plugin) ,slots)
     (cordis::register-lifecycle-plugin ',name (find-class ',name)
                                        :inject ,inject
                                        :config ,config
                                        :provide ,provide
                                        :intercept ,intercept)
     ',name))
