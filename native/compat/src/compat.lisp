;;;; compat.lisp --- the two directions of the native/cordis bridge
;;;;
;;;; The migration replaces cordis incrementally (docs/native-roadmap.md P1/P3),
;;;; so both containers exist for a while.  This system is the only place that
;;;; knows both, and it offers exactly two adapters:
;;;;
;;;;   NATIVE-CONTEXT-PLUGIN  mounts a group of native services into a cordis
;;;;                          tree; their names become cordis services.
;;;;   CORDIS-CONTEXT-SERVICE  mounts a group of cordis plugins into a native
;;;;                          context; the cordis context stays reachable.
;;;;
;;;; Each adapter owns the lifecycle of what it mounts: disposing the cordis
;;;; fiber stops the native context, and stopping the native service disposes
;;;; the cordis context.  Nothing is left half-started on either side.

(in-package #:eikonal.harness.native.compat)

;;; ---------------------------------------------------------------------------
;;; Cordis plugin specs
;;; ---------------------------------------------------------------------------

(defun %plugin-spec (spec)
  "CLASS and CONFIG from a plugin SPEC (a class name or a `(:class ...)' plist)."
  (if (and (consp spec) (getf spec :class))
      (values (getf spec :class) (getf spec :config))
      (values spec nil)))

;;; ---------------------------------------------------------------------------
;;; Native services inside a cordis tree
;;; ---------------------------------------------------------------------------

(defgeneric instantiate-hosted-service (class host config)
  (:documentation
   "Construct the native service CLASS against HOST, a cordis context, from CONFIG.

CONFIG is the row's own configuration plist, so a tree can state the service's
settings as data.  The adapter cannot know how a service wants its dependencies
wired, so a service that needs host services states the rule once, next to the
composition that mounts it.  HOST is the context the adapter is activating in.")
  (:method ((class symbol) host config)
    (declare (ignore host config))
    (error "no hosted instantiation rule for native service ~s" class)))

(defmacro define-hosted-service (class (host config) &body initargs)
  "State how CLASS is constructed against HOST.

    (define-hosted-service todo-tool (host)
      :registry (cordis:context-get host +tool-runtime-service-name+)
      :context host
      :configuration (make-todo-config '(:max-items 50)))

The adapter activates in the plugin's own child context, where sibling services
are not readable, so a rule reads them from `(cordis:context-root host)'.  That is
the one rule a composition author has to know.  CONFIG is the row's `:config', and
a rule that states no `:configuration' gets a service with its own defaults.

The macro lives beside INSTANTIATE-HOSTED-SERVICE because a rule that does not
match the service's constructor is a load-time error, not a runtime surprise."
  `(defmethod instantiate-hosted-service ((class (eql ',class)) ,host ,config)
     (declare (ignore class))
     (make-instance ',class ,@initargs)))

(cordis:defplugin-class native-context-plugin ()
  ((native :initform nil :accessor native-context-plugin-native))
  :inject nil)

(defmethod cordis:activate ((plugin native-context-plugin) scope)
  "Mount the configured native services as cordis services.

The plugin's config is a plist `(:services (list))'.  Each entry is a native
service instance, or a class name to construct through
INSTANTIATE-HOSTED-SERVICE against the surrounding context.  Activation builds and
starts a native service context in dependency order and provides each service
under its name, so `context-get' in the surrounding tree answers the same object
the native side holds."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (config (cordis:lifecycle-plugin-config plugin))
         (services (getf config :services)))
    (unless (and (listp services) services)
      (error "native-context-plugin needs a non-empty :services list"))
    (let ((native (make-service-context
                   :services (mapcar (lambda (entry)
                                       (if (service-p entry)
                                           entry
                                           (instantiate-hosted-service
                                            entry ctx (getf config :config))))
                                     services))))
      (setf (native-context-plugin-native plugin) native)
      (context-start native)
      (dolist (name (context-service-names native))
        (cordis:context-provide ctx name (context-service native name)))
      native)))

(defmethod cordis:deactivate ((plugin native-context-plugin) scope)
  "Stop the native context this plugin started, in reverse dependency order."
  (declare (ignore scope))
  (let ((native (native-context-plugin-native plugin)))
    (when native
      (context-stop native)
      (setf (native-context-plugin-native plugin) nil))
    (values)))

;;; ---------------------------------------------------------------------------
;;; Cordis plugins inside a native tree
;;; ---------------------------------------------------------------------------

(define-service cordis-context-service ()
  ((plugins :initarg :plugins :initform '() :reader cordis-context-service-plugins)
   (context :initform nil :accessor cordis-context-service-context)
   (plugin-classes :initform '() :accessor cordis-context-service-plugin-classes)))

(defmethod activate ((service cordis-context-service))
  "Mount every configured cordis plugin in one fresh cordis context.

PLUGINS is a list of plugin specs: a class name, or a plist `(:class NAME :config
VALUE)'.  The context stays reachable through
CORDIS-CONTEXT-SERVICE-CONTEXT, which is how a native consumer reads a cordis
service or dispatches a cordis event."
  (let* ((ctx (cordis:make-context))
         (mounted '()))
    (setf (cordis-context-service-context service) ctx)
    (unwind-protect
         (progn
           (dolist (spec (cordis-context-service-plugins service))
             (multiple-value-bind (class config) (%plugin-spec spec)
               (cordis:context-plugin ctx class config)
               (push class mounted)))
           (setf (cordis-context-service-plugin-classes service) (nreverse mounted))
           ctx)
      (unless (cordis-context-service-plugin-classes service)
        (ignore-errors (cordis:fiber-dispose (cordis:context-fiber ctx)))))))

(defmethod deactivate ((service cordis-context-service))
  "Dispose the cordis root fiber, and with it every mounted plugin."
  (let ((ctx (cordis-context-service-context service)))
    (when ctx
      (cordis:fiber-dispose (cordis:context-fiber ctx))
      (setf (cordis-context-service-context service) nil)
      (setf (cordis-context-service-plugin-classes service) '()))
    (values)))
