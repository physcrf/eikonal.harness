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

(defgeneric instantiate-hosted-service (name host config)
  (:documentation
   "Construct the native service CLASS against HOST, a cordis context, from CONFIG.

CONFIG is the row's own configuration plist, so a tree can state the service's
settings as data.  The adapter cannot know how a service wants its dependencies
wired, so a service that needs host services states the rule once, next to the
composition that mounts it.  HOST is the context the adapter is activating in.")
  (:method ((name t) host config)
    (declare (ignore host config))
    (error "no hosted instantiation rule for native service ~s" name)))

(defun %hosted-name (class)
  "The registry key for CLASS: a keyword, so tree data can spell it.

The rule is written with the class symbol, because MAKE-INSTANCE needs it; the key
a row states is the keyword, because a configuration file has no package and a
symbol would have to be written with a package prefix."
  (if (keywordp class)
      class
      (intern (symbol-name class) :keyword)))

(defmacro define-hosted-service (class (host config) &body initargs)
  "State how CLASS is constructed against HOST from the row's CONFIG.

    (define-hosted-service todo-tool (host config)
      :registry (cordis:context-get (cordis:context-root host) +tool-runtime-service-name+)
      :context host
      :configuration (make-todo-config (getf config :config)))

The rule is written with the class symbol because MAKE-INSTANCE needs it; the key
a row states is the keyword of that name, because a configuration file has no
package of its own.  The adapter activates in the plugin's child context, where
sibling services are not readable, so a rule reads them from the root context.
CONFIG is the row's config, so a rule that states no CONFIGURATION gets the
service's own defaults."
  `(defmethod instantiate-hosted-service ((name (eql ,(%hosted-name class)))
                                          ,host ,config)
     (declare (ignore name) (ignorable ,config))
     (make-instance ',class ,@initargs)))

(cordis:defplugin-class native-context-plugin ()
  ((native :initform nil :accessor native-context-plugin-native))
  :inject nil)

(defun %provide-pairs (provide native)
  "The (value . key) pairs to provide for PROVIDE.

PROVIDE is `:all', NIL, a list of service names, or an alist of
`(native-name . cordis-key)' when the consumer's key is not the service's own name
— which is the normal case for a ported service, whose key is a symbol from the
package that names it."
  (flet ((entry (name key)
           (cons (context-service native name) key)))
    (cond
      ((eq provide :all)
       (loop for name in (context-service-names native) collect (entry name name)))
      ((null provide) '())
      (t (loop for item in provide
               if (consp item)
                 collect (entry (car item) (cdr item))
               else
                 collect (entry item item))))))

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
    (unless (and (typep services 'sequence) (plusp (length services)))
      (error "native-context-plugin needs a non-empty :services sequence"))
    (let ((native (make-service-context
                   :services (map 'list (lambda (entry)
                                       (if (service-p entry)
                                           entry
                                           (instantiate-hosted-service
                                            entry ctx (getf config :config))))
                                     services))))
      (setf (native-context-plugin-native plugin) native)
      (context-start native)
      (dolist (pair (%provide-pairs (if (member :provide config)
                                        (getf config :provide)
                                        :all)
                                    native))
        (cordis:context-provide ctx (cdr pair) (car pair)))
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
;;; Capabilities a native service takes from the host
;;; ---------------------------------------------------------------------------
;;; A native service that needs to observe the surrounding tree takes a function,
;;; not the context: the composition root hands it `listener-capability' and the
;;; service stays free of cordis symbols.  The capability answers the disposer,
;;; which the service calls from DEACTIVATE — the same contract a plugin's
;;; context effect has.

(defun host-service (host name)
  "The service NAME as HOST sees it, falling back to the root context.

A preset's rows activate in a scope where a sibling is visible only through the
root, while a host row's plugin context sees its siblings directly; asking HOST
first and the root second is what covers both compositions."
  (handler-case (cordis:context-get host name)
    (error () (cordis:context-get (cordis:context-root host) name))))

(defun listener-capability (host)
  "A function (NAME HANDLER) registering HANDLER on HOST for event NAME.

The answer is the disposer CORDIS:CONTEXT-ON returned, so the service owns the
listener's lifetime the way DEACTIVATE expects."
  (lambda (name handler)
    (cordis:context-on host name handler)))

(defun emitter-capability (host)
  "A function (NAME &REST ARGS) emitting event NAME from HOST."
  (lambda (name &rest arguments)
    (apply #'cordis:context-emit host name arguments)))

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
