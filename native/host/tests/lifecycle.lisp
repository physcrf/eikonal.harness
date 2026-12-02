;;;; lifecycle.lisp --- dependency order, rollback, reload, scoped disposal

(in-package #:eikonal.harness.native.host/tests)

(in-suite host-suite)

;;; ---------------------------------------------------------------------------
;;; Fixture services
;;; ---------------------------------------------------------------------------

(defvar *lifecycle-log* '()
  "Lifecycle events, newest first, as (operation . service-name).")

(defun lifecycle-record (operation service)
  (push (cons operation (service-name service)) *lifecycle-log*))

(defun lifecycle-order ()
  (reverse *lifecycle-log*))

(define-service plain () ())

(define-service leaf (:dependencies :plain)
  ((plain :initarg :plain :reader leaf-plain)))

(define-service root (:dependencies :leaf)
  ((leaf :initarg :leaf :reader root-leaf)))

(define-service failing (:dependencies :plain)
  ((plain :initarg :plain :reader failing-plain)))

(define-service provisioner ()
  ((proof :initform nil :accessor provisioner-proof)))

(define-service cycle-a (:dependencies :cycle-b) ())
(define-service cycle-b (:dependencies :cycle-a) ())

(define-service migrator ()
  ((migrations :initform 0 :accessor migrator-migrations)))

(defmethod activate ((service plain)) (lifecycle-record :activate service))
(defmethod deactivate ((service plain)) (lifecycle-record :deactivate service))

(defmethod activate ((service leaf)) (lifecycle-record :activate service))
(defmethod deactivate ((service leaf)) (lifecycle-record :deactivate service))

(defmethod activate ((service root)) (lifecycle-record :activate service))
(defmethod deactivate ((service root)) (lifecycle-record :deactivate service))

(defmethod activate ((service failing))
  (lifecycle-record :activate service)
  ;; Everything registered here must be withdrawn by the rollback.
  (context-effect (service-owner service)
                  (lambda ()
                    (lambda ()
                      (push (cons :frame-disposed (service-name service))
                            *lifecycle-log*))))
  (context-provide (service-owner service) :failing-provision :leaked)
  (error "the failing service refuses to start"))

(defmethod deactivate ((service failing))
  (lifecycle-record :deactivate service))

(defmethod activate ((service provisioner))
  (lifecycle-record :activate service)
  (setf (provisioner-proof service)
        (context-provide (service-owner service) :provided-by-provisioner :yes)))

(defmethod deactivate ((service provisioner))
  (lifecycle-record :deactivate service))

(defmethod activate ((service migrator)) (lifecycle-record :activate service))
(defmethod deactivate ((service migrator)) (lifecycle-record :deactivate service))
(defmethod migrate-state ((service migrator))
  (lifecycle-record :migrate service)
  (incf (migrator-migrations service)))

(defun a-tree ()
  (let* ((plain (make-plain))
         (leaf (make-leaf :plain plain))
         (root (make-root :leaf leaf)))
    (list plain leaf root)))

;;; ---------------------------------------------------------------------------
;;; Cases
;;; ---------------------------------------------------------------------------

(test services-mount-in-dependency-order
  (let* ((host (make-host-context))
         (services (a-tree)))
    (setf *lifecycle-log* '())
    (let ((mounted (context-mount-services host (reverse services))))
      (is (equal '((:activate . :plain) (:activate . :leaf) (:activate . :root))
                 (lifecycle-order)))
      (is (equal '(:plain :leaf :root)
                 (mapcar #'service-name mounted)))
      (is (every #'service-active-p services)))))

(test disposing-the-host-deactivates-in-reverse-order
  (let* ((host (make-host-context))
         (services (a-tree)))
    (context-mount-services host services)
    (setf *lifecycle-log* '())
    (dispose-context host)
    (is (equal '((:deactivate . :root) (:deactivate . :leaf) (:deactivate . :plain))
               (lifecycle-order)))
    (is (notany #'service-active-p services))
    (is (eq :disposed (fiber-state (context-fiber host))))))

(test a-missing-dependency-is-refused-before-anything-starts
  (let* ((host (make-host-context))
         (orphan (make-leaf :plain (make-plain))))
    (setf *lifecycle-log* '())
    (signals missing-dependency
      (context-mount-services host (list orphan)))
    (is (null (lifecycle-order)))
    (is (null (context-service host :leaf :errorp nil)))))

(test a-dependency-cycle-is-refused
  (let ((host (make-host-context)))
    (signals dependency-cycle
      (context-mount-services host (list (make-cycle-a) (make-cycle-b))))))

(test a-failed-start-rolls-back-what-started
  (let* ((host (make-host-context))
         (plain (make-plain))
         (failing (make-failing :plain plain)))
    (setf *lifecycle-log* '())
    (signals service-activation-failed
      (context-mount-services host (list plain failing)))
    (is (not (service-active-p plain)))
    (is (not (service-active-p failing)))
    (is (null (context-service host :plain :errorp nil)))
    (is (null (context-get host :failing-provision :strict nil)))
    (is (member '(:frame-disposed . :failing) (lifecycle-order) :test #'equal))
    (is (member '(:deactivate . :plain) (lifecycle-order) :test #'equal))
    (is (eq :failed (fiber-state (context-fiber host))))
    (signals service-activation-failed (fiber-await (context-fiber host)))))

(test unmounting-withdraws-a-provision
  (let* ((host (make-host-context))
         (service (make-provisioner)))
    (context-mount-services host (list service))
    (is (eq :yes (context-get host :provided-by-provisioner)))
    (is (context-unmount-service host service))
    (is (null (context-get host :provided-by-provisioner :strict nil)))
    (is (not (service-active-p service)))
    (is (null (context-unmount-service host service)))))

(test reload-keeps-identity-and-runs-the-migration
  (let* ((host (make-host-context))
         (service (make-migrator)))
    (context-mount-services host (list service))
    (setf *lifecycle-log* '())
    (let ((again (context-reload host :migrator)))
      (is (eq service again))
      (is (= 1 (migrator-migrations service)))
      (is (equal '((:deactivate . :migrator)
                   (:migrate . :migrator)
                   (:activate . :migrator))
                 (lifecycle-order))))))

(test reloading-an-inactive-service-is-refused
  (let ((host (make-host-context)))
    (context-provide host :not-a-service :value)
    (signals service-not-active (context-reload host :not-a-service))
    (signals unknown-service (context-reload host :absent))))

(test a-scope-disposes-its-own-services-and-leaves-the-parent-running
  (let* ((host (make-host-context))
         (scope (context-extend host :name "scope"))
         (plain (make-plain))
         (leaf (make-leaf :plain plain)))
    (context-mount-services host (list plain))
    (context-mount-services scope (list leaf))
    (setf *lifecycle-log* '())
    (dispose-context scope)
    (is (not (service-active-p leaf)))
    (is (service-active-p plain))
    (is (equal '((:deactivate . :leaf)) (lifecycle-order)))))

(test a-fiber-await-settles-an-active-fiber
  (let* ((host (make-host-context))
         (service (make-plain)))
    (context-mount-services host (list service))
    (is (eq (context-fiber host) (fiber-await (context-fiber host))))))

(test service-ctx-answers-the-owner-and-a-specialization-wins
  (let* ((host (make-host-context))
         (service (make-plain)))
    (is (null (service-ctx service)))
    (context-mount-services host (list service))
    (is (eq host (service-ctx service)))
    (is (null (service-config service)))))

(test mount-bundle-publishes-into-the-parent-and-disposal-withdraws
  (let* ((host (make-host-context))
         (plain (make-plain))
         (leaf (make-leaf :plain plain))
         (fiber (context-mount-bundle host (list plain)
                                      :provide (list (cons :plain :the-plain)))))
    (is (eq plain (context-get host :the-plain)))
    (is (service-active-p plain))
    (dispose-context (fiber-ctx fiber))
    (is (null (context-get host :the-plain :strict nil)))
    (is (not (service-active-p plain)))))

(test a-refused-bundle-leaves-nothing-published
  (let* ((host (make-host-context))
         (plain (make-plain))
         (fiber (context-mount-bundle host (list plain (make-failing :plain plain))
                                      :provide :all)))
    ;; The failed activation is recorded on the bundle's fiber, as an entry mount
    ;; records it; FIBER-AWAIT re-signals the cause.
    (is (eq :failed (fiber-state fiber)))
    (is (typep (fiber-error fiber) 'service-activation-failed))
    (is (null (context-get host :failing-provision :strict nil)))
    (is (null (context-get host :plain :strict nil)))
    (is (not (service-active-p plain)))))
