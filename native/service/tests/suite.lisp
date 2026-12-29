;;;; suite.lisp --- the native service protocol's checks
;;;;
;;;; The cases pin the four promises the migration relies on: start order follows
;;;; dependencies, a failed start rolls back, registration rejects the two graph
;;;; mistakes (duplicate, cycle) at composition time, and a reload keeps object
;;;; identity while running the migration hook between deactivate and activate.

(in-package #:eikonal.harness.native.service/tests)

(def-suite service-suite
  :description "Native service objects, dependency order, and lifecycle.")

(in-suite service-suite)

(defvar *log* '()
  "Lifecycle events, newest first, as (operation . service-name).")

(defun log-event (operation service)
  (push (cons operation (service-name service)) *log*))

(defun log-order ()
  "Lifecycle events in call order."
  (reverse *log*))

;;; ---------------------------------------------------------------------------
;;; Fixture services
;;; ---------------------------------------------------------------------------

(define-service plain () ())

(define-service leaf (:dependencies :plain)
  ((plain :initarg :plain :reader leaf-plain)))

(define-service root (:dependencies :leaf)
  ((leaf :initarg :leaf :reader root-leaf)))

(define-service failing (:dependencies :plain)
  ((plain :initarg :plain :reader failing-plain)))

(define-service cycle-a (:dependencies :cycle-b) ())
(define-service cycle-b (:dependencies :cycle-a) ())

(define-service flaky (:dependencies :plain)
  ((attempts :initform 0 :accessor flaky-attempts)))

(define-service after-flaky (:dependencies :flaky) ())

(define-service reload-refuses (:dependencies :plain)
  ((plain :initarg :plain :reader reload-refuses-plain)
   (attempts :initform 0 :accessor reload-refuses-attempts)))

(define-service requires-service (:requires (list :plain)) ())

(defmethod activate ((service reload-refuses))
  (incf (reload-refuses-attempts service))
  (when (> (reload-refuses-attempts service) 1)
    (error "the reloaded service refuses to start")))

(define-service stop-refuses () ())

(defmethod deactivate ((service stop-refuses))
  (error "the service refuses to stop"))

(define-service migrator ()
  ((migrations :initform 0 :accessor migrator-migrations)))

(defmethod activate ((service plain)) (log-event :activate service))
(defmethod deactivate ((service plain)) (log-event :deactivate service))

(defmethod activate ((service leaf)) (log-event :activate service))
(defmethod deactivate ((service leaf)) (log-event :deactivate service))

(defmethod activate ((service root)) (log-event :activate service))
(defmethod deactivate ((service root)) (log-event :deactivate service))

(defmethod activate ((service failing))
  (log-event :activate service)
  (error "the failing service refuses to start"))

(defmethod deactivate ((service failing)) (log-event :deactivate service))

(defmethod activate ((service flaky))
  (incf (flaky-attempts service))
  (log-event :activate service)
  (when (= 1 (flaky-attempts service))
    (error "transient activation failure")))

(defmethod activate ((service after-flaky)) (log-event :activate service))

(defmethod activate ((service migrator)) (log-event :activate service))
(defmethod deactivate ((service migrator)) (log-event :deactivate service))
(defmethod migrate-state ((service migrator))
  (log-event :migrate service)
  (incf (migrator-migrations service)))

(defvar *disposals* '()
  "Disposal tags recorded by the disposable fixtures, in execution order.")

(defun note-disposal (tag)
  "A disposer that appends TAG to *DISPOSALS*."
  (lambda ()
    (setf *disposals* (append *disposals* (list tag)))))

(define-service disposable (:mixins disposable-service-mixin) ())

(defmethod activate ((service disposable))
  (service-add-disposers
   service
   (list (note-disposal :first)
         (note-disposal :second))))

(define-service failing-disposable (:mixins disposable-service-mixin) ())

(define-service custom-disposable (:mixins disposable-service-mixin) ())

(defmethod activate ((service custom-disposable))
  (service-add-disposers
   service
   (list (note-disposal :first)
         (note-disposal :second))))

(defmethod deactivate ((service custom-disposable))
  (setf *disposals* (append *disposals* (list :custom)))
  (call-next-method))

(defun a-tree ()
  "PLAIN <- LEAF <- ROOT, constructed bottom-up like a composition root does."
  (let* ((plain (make-plain))
         (leaf (make-leaf :plain plain))
         (root (make-root :leaf leaf)))
    (make-service-context :services (list plain leaf root))))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test define-service-states-name-and-dependencies
  (let ((leaf (make-leaf :plain (make-plain))))
    (is (eq :leaf (service-name leaf)))
    (is (equal '(:plain) (service-dependencies leaf)))
    (is (service-p leaf))
    (is (typep leaf 'leaf))))

(test define-service-exposes-class-dependency-metadata
  (is (equal '(:plain) (service-dependency-names 'leaf)))
  (is (equal '(:plain) (service-dependency-names 'requires-service)))
  (is (null (service-dependency-names 'plain))))

(test invalid-class-dependency-metadata-is-refused
  (signals error
    (eval '(define-service bad-requires-service (:requires 42) ()))))

(test start-activates-dependencies-first
  (let ((context (a-tree)))
    (setf *log* '())
    (context-start context)
    (is (equal '((:activate . :plain) (:activate . :leaf) (:activate . :root))
               (log-order)))
    (is (context-started-p context))
    (is (every #'service-active-p
               (mapcar (lambda (name) (context-service context name))
                       '(:plain :leaf :root))))))

(test stop-deactivates-in-reverse-order
  (let ((context (a-tree)))
    (context-start context)
    (setf *log* '())
    (context-stop context)
    (is (equal '((:deactivate . :root) (:deactivate . :leaf) (:deactivate . :plain))
               (log-order)))
    (is (not (context-started-p context)))))

(test dependencies-arrive-as-objects
  (let* ((plain (make-plain))
         (leaf (make-leaf :plain plain)))
    (is (eq plain (leaf-plain leaf)))))

(test missing-dependency-is-refused-at-start
  ;; LEAF is registered, the PLAIN it depends on is not.
  (let ((context (make-service-context :services (list (make-leaf :plain (make-plain))))))
    (signals missing-dependency (context-start context))))

(test duplicate-registration-is-refused
  (let ((context (make-service-context :services (list (make-plain)))))
    (signals duplicate-service (context-register context (make-plain)))))

(test a-cycle-is-refused-at-start
  (let ((context (make-service-context :services (list (make-cycle-a)
                                                       (make-cycle-b)))))
    (signals dependency-cycle (context-start context))))

(test a-failed-start-rolls-back
  (let* ((plain (make-plain))
         (failing (make-failing :plain plain))
         (context (make-service-context :services (list plain failing))))
    (setf *log* '())
    (signals error (context-start context))
    (is (equal '((:activate . :plain) (:activate . :failing) (:deactivate . :plain))
               (log-order)))
    (is (not (service-active-p plain)))
    (is (not (service-active-p failing)))
    (is (not (context-started-p context)))))

(test reload-keeps-identity-and-runs-the-migration
  (let* ((service (make-migrator))
         (context (make-service-context :services (list service))))
    (context-start context)
    (setf *log* '())
    (let ((again (context-reload context :migrator)))
      (is (eq service again))
      (is (= 1 (migrator-migrations service)))
      (is (equal '((:deactivate . :migrator)
                   (:migrate . :migrator)
                   (:activate . :migrator))
                 (log-order))))))

(test a-failed-reload-leaves-the-service-inactive
  ;; RELOAD-SERVICE used to call DEACTIVATE/ACTIVATE without touching the flag,
  ;; so a failed ACTIVATE left a stopped instance advertised as active.
  (let* ((plain (make-plain))
         (service (make-reload-refuses :plain plain))
         (context (make-service-context :services (list plain service))))
    (context-start context)
    (is (service-active-p service))
    (signals error (reload-service service))
    (is (not (service-active-p service)))
    (signals service-not-active (context-reload context :reload-refuses))))

(test a-failed-stop-still-clears-the-context-and-every-flag
  ;; CONTEXT-STOP used to abort at the first failing DEACTIVATE, leaving the
  ;; remaining services running while the context still said "started".
  (let* ((plain (make-plain))
         (bad (make-stop-refuses))
         (context (make-service-context :services (list plain bad))))
    (context-start context)
    (signals error (context-stop context))
    (is (not (context-started-p context)))
    (is (not (service-active-p bad)))
    (is (not (service-active-p plain)))
    (is (null (context-order context)))))

(test retry-service-re-enters-activation
  (let* ((plain (make-plain))
         (flaky (make-flaky))
         (context (make-service-context :services (list plain flaky))))
    (handler-bind ((service-activation-failed
                     (lambda (condition)
                       (declare (ignore condition))
                       (invoke-restart 'retry-service))))
      (context-start context))
    (is (= 2 (flaky-attempts flaky)))
    (is (service-active-p flaky))
    (is (context-started-p context))))

(test skip-service-lets-the-start-continue
  (let* ((plain (make-plain))
         (flaky (make-flaky))
         (after (make-after-flaky))
         (context (make-service-context :services (list plain flaky after))))
    (handler-bind ((service-activation-failed
                     (lambda (condition)
                       (declare (ignore condition))
                       (invoke-restart 'skip-service))))
      (context-start context))
    (is (not (service-active-p flaky)))
    (is (service-active-p after))
    (is (context-started-p context))))

(test abort-start-rolls-back-what-started
  (let* ((plain (make-plain))
         (flaky (make-flaky))
         (context (make-service-context :services (list plain flaky))))
    (handler-bind ((service-activation-failed
                     (lambda (condition)
                       (declare (ignore condition))
                       (invoke-restart 'abort-start))))
      (signals error (context-start context)))
    (is (not (service-active-p plain)))
    (is (not (context-started-p context)))))

(test start-twice-is-refused
  (let ((context (a-tree)))
    (context-start context)
    (signals context-already-started (context-start context))))

(test unknown-service-answers-nil-when-asked
  (let ((context (make-service-context)))
    (signals unknown-service (context-service context :nope))
    (is (null (context-service context :nope :errorp nil)))))

(test a-disposable-service-drains-newest-first
  (let ((service (make-disposable)))
    (is (typep service 'disposable-service-mixin))
    (setf *disposals* '())
    (activate service)
    (deactivate service)
    (is (equal '(:second :first) *disposals*))
    ;; A second DEACTIVATE sees an empty list and is a no-op.
    (deactivate service)
    (is (equal '(:second :first) *disposals*))))

(test activation-clears-the-previous-disposer-list
  (let ((service (make-disposable)))
    (setf *disposals* '())
    (activate service)
    (deactivate service)
    (setf *disposals* '())
    (activate service)
    (deactivate service)
    (is (equal '(:second :first) *disposals*))))

(test a-subclass-can-do-more-teardown-around-the-drain
  (let ((service (make-custom-disposable)))
    (setf *disposals* '())
    (activate service)
    (deactivate service)
    (is (equal '(:custom :second :first) *disposals*))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests service-suite "Native service protocol")

(test deactivate-collects-first-failure-and-runs-every-disposer
  (let ((service (make-failing-disposable))
        (ran nil))
    (service-add-disposers
     service
     (list (lambda () (error "the first disposer fails"))
           (lambda () (setf ran t))))
    (signals error (deactivate service))
    (is (eq t ran))
    (is (null (service-disposers service)))))

(test a-malformed-definition-is-an-expansion-error
  (signals error
    (macroexpand-1 '(define-service bad-service (:mixins 42) ())))
  (signals error
    (macroexpand-1 '(define-service bad-service (:dependencies 42) ())))
  (signals error
    (macroexpand-1 '(define-service 42 () ()))))
