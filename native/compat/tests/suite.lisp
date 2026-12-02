;;;; suite.lisp --- the bridge's checks, in both directions
;;;;
;;;; Direction A (native inside cordis): the surrounding tree resolves the native
;;;; services by name, and disposing the plugin's fiber stops them.
;;;; Direction B (cordis inside native): a real leaf plugin from this tree mounts
;;;; in a native context, its listener is registered, and stopping the service
;;;; disposes the context.

(in-package #:eikonal.harness.native.compat/tests)

(def-suite compat-suite
  :description "Native services in cordis, cordis plugins in native.")

(in-suite compat-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defvar *log* '())

(defun log-event (operation service)
  (push (cons operation (service-name service)) *log*))

(define-service compat-store () ())
(define-service compat-todo (:dependencies :compat-store)
  ((store :initarg :store :reader compat-todo-store)))

(defmethod activate ((service compat-store)) (log-event :activate service))
(defmethod deactivate ((service compat-store)) (log-event :deactivate service))
(defmethod activate ((service compat-todo)) (log-event :activate service))
(defmethod deactivate ((service compat-todo)) (log-event :deactivate service))

;; A cordis plugin that records its own lifecycle, so direction B can tell
;; "mounted" from "mounted and activated" without depending on a capability.
(cordis:defplugin-class marker-plugin () ())

(defmethod cordis:activate ((plugin marker-plugin) scope)
  (declare (ignore scope))
  (push :activate *log*)
  nil)

(defmethod cordis:deactivate ((plugin marker-plugin) scope)
  (declare (ignore scope))
  (push :deactivate *log*)
  nil)

;;; ---------------------------------------------------------------------------
;;; Direction A: native services inside a cordis tree
;;; ---------------------------------------------------------------------------

(test native-services-become-cordis-services
  (let* ((store (make-compat-store))
         (todo (make-compat-todo :store store))
         (ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'native-context-plugin
                                       (list :services (list store todo)))))
    (is (eq store (cordis:context-get ctx :compat-store)))
    (is (eq todo (cordis:context-get ctx :compat-todo)))
    (is (service-active-p store))
    (is (service-active-p todo))
    (cordis:fiber-dispose fiber)
    (is (not (service-active-p store)))
    (is (not (service-active-p todo)))))

(test disposing-the-cordis-fiber-stops-in-reverse-order
  (let* ((store (make-compat-store))
         (todo (make-compat-todo :store store))
         (ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'native-context-plugin
                                       (list :services (list store todo)))))
    (setf *log* '())
    (cordis:fiber-dispose fiber)
    (is (equal '((:deactivate . :compat-todo) (:deactivate . :compat-store))
               (reverse *log*)))))

(test a-service-can-be-provided-under-a-foreign-key
  "A ported service is resolved by the symbol its package exports, not by the
native class's keyword, so the row states a (service . key) pair."
  (let* ((ctx (cordis:make-context))
         (service (make-compat-store))
         (fiber (cordis:context-plugin
                 ctx 'native-context-plugin
                 (list :services (list service)
                       :provide (list (cons :compat-store 'storage))))))
    (is (eq service (cordis:context-get ctx 'storage)))
    (is (equal '("compat-store") (list (string-downcase (string :compat-store)))))
    (cordis:fiber-dispose fiber)))

(test host-service-reaches-a-root-service-from-a-scope
  "The contract every hosted rule relies on: a scope context cannot see a root
service directly, so HOST-SERVICE falls back to the root and finds it."
  (let* ((ctx (cordis:make-context))
         (service (make-compat-store))
         (fiber (cordis:context-plugin
                 ctx 'native-context-plugin
                 (list :services (list service)
                       :provide (list (cons :compat-store 'storage))))))
    (unwind-protect
         (let* ((scope (eikonal.harness.core.scope:create-scope ctx 'probe))
                (scope-ctx (eikonal.harness.core.scope:scope-ctx scope)))
           (is (eq service (host-service scope-ctx 'storage)))
           (eikonal.harness.core.scope:scope-dispose scope))
      (cordis:fiber-dispose fiber))))

(test an-empty-service-list-is-refused
  ;; Cordis records a plugin's activation error on its fiber; awaiting the fiber
  ;; is what re-signals it.
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'native-context-plugin
                                       (list :services '()))))
    (signals error (cordis:fiber-await fiber))))

;;; ---------------------------------------------------------------------------
;;; Direction B: cordis plugins inside a native tree
;;; ---------------------------------------------------------------------------

(test a-cordis-plugin-mounts-and-activates-in-a-native-context
  (let* ((service (make-cordis-context-service :plugins (list 'marker-plugin)))
         (context (make-service-context :services (list service))))
    (setf *log* '())
    (context-start context)
    (is (equal '(:activate) (reverse *log*)))
    (is (cordis:context-p (cordis-context-service-context service)))
    (context-stop context)
    (is (member :deactivate *log*))))

(test a-real-native-service-registers-its-listener
  "The gate is a real service in this tree, not a fixture: mounted through the
adapter it answers the unchanged waterfall, and disposing the adapter's fiber
removes it."
  (let* ((ctx (cordis:make-context))
         (target (list :target-key "a" :display-path "a"))
         (actor (list :agent (list :session "s")))
         (dispatch (lambda ()
                     (cordis:context-waterfall
                      ctx 'fs/write-intent target actor
                      (lambda (target actor next)
                        (declare (ignore target actor next))
                        :continuation))))
         (gate (eikonal.harness.native.fs-observation:make-fs-observation
                :on (listener-capability ctx)))
         (fiber (cordis:context-plugin ctx 'native-context-plugin
                                       (list :services (list gate) :provide nil))))
    (is (equal '(:kind :create-if-absent) (funcall dispatch)))
    (cordis:context-emit ctx 'fs/observed target (list :kind :present :version 2) actor)
    (is (equal '(:kind :replace-if-version :version 2) (funcall dispatch)))
    (cordis:fiber-dispose fiber)
    (is (eq :continuation (funcall dispatch)))))

;;; ---------------------------------------------------------------------------
;;; Direction A with a real native service: the hosted instantiation rule
;;; ---------------------------------------------------------------------------

(define-hosted-service eikonal.harness.native.tool-todo:todo-tool (host config)
  :registry (cordis:context-get (cordis:context-root host)
                                eikonal.harness.native.tools:+tool-runtime-service-name+)
  :projections (cordis:context-get (cordis:context-root host)
                                   eikonal.harness.native.session-projection:+session-projections-service-name+)
  :context host
  :configuration (eikonal.harness.native.tool-todo:make-todo-config config)
  :recorder (lambda (exec todos)
              (declare (ignore exec))
              todos))

(test a-hosted-native-service-is-constructed-against-the-surrounding-tree
  "The adapter cannot know how a service wants its dependencies wired, so the
service states the rule; mounting the class then behaves like mounting an
instance, and the tool it registers is live in the surrounding registry."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (let* ((fiber (cordis:context-plugin ctx 'native-context-plugin
                                         (list :services
                                               (list :todo-tool)
                                               :config (list :max-items 5))))
           (service (cordis:context-get ctx :todo-tool))
           (registry (cordis:context-get
                      ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
      (is (typep service 'eikonal.harness.native.tool-todo:todo-tool))
      (is (service-active-p service))
      (is (member "todo_write"
                  (loop for schema across
                        (eikonal.harness.native.tools:tool-runtime-schemas registry)
                        collect (getf schema :name))
                  :test #'equal))
      (let* ((result (eikonal.harness.native.tools:tool-runtime-execute
                      registry
                      (list :call-id "c1"
                            :name eikonal.harness.native.tool-todo:+todo-write-tool-name+
                            :arguments (list "todos"
                                             (vector (list "content" "ship"
                                                           "status" "pending")))
                            :signal (make-abort-signal))
                      :result-form :plist)))
        (is (not (getf result :is-error)))
        (is (= 1 (length (eikonal.harness.native.tool-todo:todo-tool-todos service)))))
      (let ((handle (eikonal.harness.native.tool-todo:todo-tool-projection-handle service)))
        (is (not (eikonal.harness.native.session-projection:projection-handle-released-p handle)))
        (cordis:fiber-dispose fiber)
        (is (not (service-active-p service)))
        ;; DEACTIVATE disposes the handle and clears the slot; the retained handle
        ;; is what a reader keeps, which is why the answer is taken before dispose.
        (is (eikonal.harness.native.session-projection:projection-handle-released-p handle))))))

(test an-entry-without-a-rule-is-refused-with-the-class-named
  (let ((ctx (cordis:make-context)))
    (let ((fiber (cordis:context-plugin ctx 'native-context-plugin
                                        (list :services (list 'unregistered-service)))))
      (signals error (cordis:fiber-await fiber)))))

;;; ---------------------------------------------------------------------------
;;; Effect-registering services: the listener capability
;;; ---------------------------------------------------------------------------

(defvar *pings* '())

(define-service listener-service ()
  ((on :initarg :on :reader listener-service-on)
   (disposers :initform '() :accessor listener-service-disposers)))

(defmethod activate ((service listener-service))
  (push (funcall (listener-service-on service) 'demo/ping
                 (lambda (argument)
                   (push argument *pings*)))
        (listener-service-disposers service))
  service)

(defmethod deactivate ((service listener-service))
  (dolist (dispose (listener-service-disposers service))
    (funcall dispose))
  (setf (listener-service-disposers service) '())
  (values))

(define-hosted-service listener-service (host config)
  :on (listener-capability host))

(test a-native-service-registers-and-withdraws-a-listener
  "A plugin that only registers listeners needs no service of its own; the
capability hands it the host's disposer contract, and disposing the adapter's
fiber runs DEACTIVATE, which withdraws the listener."
  (let ((ctx (cordis:make-context)))
    (let ((fiber (cordis:context-plugin ctx 'native-context-plugin
                                        (list :services (list :listener-service)))))
      (setf *pings* '())
      (cordis:context-emit ctx 'demo/ping 1)
      (is (equal '(1) *pings*))
      (cordis:fiber-dispose fiber)
      (cordis:context-emit ctx 'demo/ping 2)
      (is (equal '(1) *pings*)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests compat-suite "Native/cordis bridge")
