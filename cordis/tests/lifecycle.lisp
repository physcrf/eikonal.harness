;;;; lifecycle.lisp --- plugin scope release semantics

(in-package #:cordis/tests)

(in-suite cordis-suite)

(test plugin-scope-runs-disposers-newest-first-and-once
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (order '()))
    (plugin-scope-add-disposer scope (lambda () (setf order (nconc order (list :first)))))
    (plugin-scope-add-disposer scope (lambda () (setf order (nconc order (list :second)))))
    (plugin-scope-dispose scope)
    (is (equal '(:second :first) order))
    (plugin-scope-dispose scope)
    (is (equal '(:second :first) order))))

(test plugin-scope-prints-the-releases-it-still-holds
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx)))
    (is (search "0 disposers" (princ-to-string scope)))
    (plugin-scope-add-disposer scope (lambda () nil))
    (plugin-scope-add-disposer scope (lambda () nil))
    (is (search "2 disposers" (princ-to-string scope)))
    (plugin-scope-dispose scope)
    (is (search "0 disposers" (princ-to-string scope)))))

(test plugin-scope-keeps-running-after-a-disposer-error
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (order '())
         (reported nil))
    (plugin-scope-add-disposer scope (lambda () (setf order (nconc order (list :last)))))
    (plugin-scope-add-disposer scope (lambda () (error "disposer boom")))
    (handler-case (plugin-scope-dispose scope)
      (error (condition) (setf reported (princ-to-string condition))))
    (is (equal '(:last) order))
    (is (search "disposer boom" reported))))

(test plugin-scope-dispose-is-not-reentrant
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (order '())
         (reentered nil))
    (plugin-scope-add-disposer scope (lambda () (setf order (nconc order (list :outer)))))
    (plugin-scope-add-disposer scope
                               (lambda ()
                                 (setf reentered t)
                                 (plugin-scope-dispose scope)))
    (plugin-scope-dispose scope)
    (is (not (null reentered)))
    ;; The stack is cleared before the first call, so the nested disposal
    ;; cannot run :outer a second time.
    (is (equal '(:outer) order))))

(test with-plugin-scope-disposes-even-when-the-body-signals
  (let* ((ctx (make-context))
         (scope (make-instance 'plugin-scope :ctx ctx))
         (disposed 0))
    (handler-case
        (with-plugin-scope (scope)
          (plugin-scope-add-disposer scope (lambda () (incf disposed)))
          (error "boom"))
      (error () nil))
    (is (= 1 disposed))))

(defplugin-class validated-lifecycle-plugin () ()
  :config (lambda (config)
            (unless (getf config :expected)
              (error "validated-lifecycle-plugin: expected :expected"))
            config))

(defmethod activate ((plugin validated-lifecycle-plugin) scope)
  (declare (ignore plugin scope))
  nil)

(test lifecycle-plugin-runs-its-config-validator
  (let ((ctx (make-context)))
    (is (eq :failed
            (fiber-state (context-plugin ctx 'validated-lifecycle-plugin
                                         (list :bad t)))))
    (is (eq :active
            (fiber-state (context-plugin ctx 'validated-lifecycle-plugin
                                         (list :expected t)))))))

(defplugin-class provided-lifecycle-plugin () ()
  :provide 'lifecycle-test-service)

(defmethod activate ((plugin provided-lifecycle-plugin) scope)
  (declare (ignore plugin scope))
  nil)

(test lifecycle-plugin-provides-and-withdraws-its-service
  (let* ((ctx (make-context))
         (fiber (context-plugin ctx 'provided-lifecycle-plugin)))
    (is (typep (context-get ctx 'lifecycle-test-service)
               'provided-lifecycle-plugin))
    (fiber-dispose fiber)
    (is (null (context-get ctx 'lifecycle-test-service)))))

(test asdf-style-activation-by-class
  (let* ((ctx (make-context))
         (plugin (activate-plugin-class 'provided-lifecycle-plugin ctx nil)))
    (is (typep plugin 'provided-lifecycle-plugin))
    (is (typep (context-get ctx 'lifecycle-test-service)
               'provided-lifecycle-plugin))
    (fiber-dispose (context-fiber ctx))
    (is (null (context-get ctx 'lifecycle-test-service)))))

;;; ---------------------------------------------------------------------------
;;; Skipping a plugin that refuses to activate
;;; ---------------------------------------------------------------------------

(defvar *failing-activation-disposals* '())
(defvar *failing-activation-provided* nil)

(defplugin-class failing-lifecycle-plugin () ()
  :provide 'failing-test-service)

(defmethod activate ((plugin failing-lifecycle-plugin) scope)
  (declare (ignore plugin))
  (plugin-scope-add-disposer
   scope (lambda () (push :disposed *failing-activation-disposals*)))
  (error "failing-lifecycle-plugin: activation refused"))

(test a-failing-activation-withdraws-what-it-registered
  "A failed activation leaves no half-active plugin behind."
  (let ((ctx (make-context))
        (caught nil))
    (setf *failing-activation-disposals* '())
    (handler-case (activate-plugin-class 'failing-lifecycle-plugin ctx nil)
      (error (condition) (setf caught condition)))
    (is (not (null caught)))
    (is (null (context-get ctx 'failing-test-service)))
    (is (equal '(:disposed) *failing-activation-disposals*))))

(test the-activation-failure-is-signalled-before-the-error
  "A handler can see the recoverable condition and invoke SKIP-PLUGIN from it."
  (let ((ctx (make-context))
        (cause nil))
    (setf *failing-activation-disposals* '())
    (handler-bind ((plugin-activation-failed
                     (lambda (condition)
                       (setf cause (plugin-activation-failed-cause condition))
                       (invoke-restart 'skip-plugin))))
      (is (null (activate-plugin-class 'failing-lifecycle-plugin ctx nil))))
    (is (typep cause 'error))
    (is (equal '(:disposed) *failing-activation-disposals*))))

(test a-failing-activation-can-be-skipped-with-a-restart
  "SKIP-PLUGIN disables the plugin, releases its scope, and answers NIL."
  (let ((ctx (make-context))
        (result :unset))
    (setf *failing-activation-disposals* '())
    (handler-bind ((error (lambda (condition)
                            (when (find-restart 'cordis:skip-plugin condition)
                              (invoke-restart 'cordis:skip-plugin)))))
      (setf result (activate-plugin-class 'failing-lifecycle-plugin ctx nil)))
    (is (null result))
    (is (null (context-get ctx 'failing-test-service)))
    (is (equal '(:disposed) *failing-activation-disposals*))))
