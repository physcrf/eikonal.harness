;;;; context.lisp --- registry, parent chain, effects, injection, disposal

(in-package #:eikonal.harness.native.host/tests)

(in-suite host-suite)

(test provide-and-get-through-the-parent-chain
  (let* ((host (make-host-context :name "context-test"))
         (child (context-extend host :name "child")))
    (context-provide host :greeting "hello")
    (is (string= "hello" (context-get host :greeting)))
    (is (string= "hello" (context-get child :greeting)))
    (is (string= "hello" (context-service child :greeting)))
    (is (eq host (context-root child)))
    (is (eq host (context-parent child)))
    (is (member :greeting (context-service-names child) :test #'equal))))

(test a-child-signals-for-an-unknown-name
  (let* ((host (make-host-context))
         (child (context-extend host)))
    (is (null (context-get host :nowhere)))
    (signals unknown-service (context-get child :nowhere))
    (is (null (context-get child :nowhere :strict nil)))
    (signals unknown-service (context-service child :nowhere))
    (is (null (context-service child :nowhere :errorp nil)))))

(test host-service-defaults-to-nil-and-errorp-is-typed
  (let ((host (make-host-context :name "host-service-test")))
    (is (null (host-service host :nowhere)))
    (signals unknown-service (host-service host :nowhere :errorp t))
    (context-provide host :present 7)
    (is (= 7 (host-service host :present)))))

(test a-second-provide-refuses-to-shadow
  (let ((host (make-host-context)))
    (context-provide host :name 1)
    (signals duplicate-service (context-provide host :name 2))
    (is (= 1 (context-get host :name)))))

(test a-provision-disposer-removes-only-what-it-registered
  (let* ((host (make-host-context))
         (dispose (context-provide host :name :first)))
    (funcall dispose)
    (is (null (context-get host :name :strict nil)))
    ;; Disposing twice is a no-op, and a replacement provision is not removed
    ;; by the stale disposer.
    (funcall dispose)
    (context-provide host :name :second)
    (funcall dispose)
    (is (eq :second (context-get host :name)))))

(test context-set-replaces-the-value
  (let ((host (make-host-context)))
    (context-provide host :answer 41)
    (context-set host :answer 42)
    (is (= 42 (context-get host :answer)))
    (signals unknown-service (context-set host :missing 1))))

(test effects-run-in-reverse-registration-order
  (let ((host (make-host-context))
        (order '()))
    (context-effect host
                    (lambda ()
                      (push :first-registered order)
                      (lambda () (push :first-disposed order))))
    (context-effect host
                    (lambda ()
                      (push :second-registered order)
                      (lambda () (push :second-disposed order))))
    (is (equal '(:second-registered :first-registered) order))
    (dispose-context host)
    (is (equal '(:first-disposed :second-disposed
                 :second-registered :first-registered)
               order))
    (is (eq :disposed (fiber-state (context-fiber host))))
    ;; A second disposal is a no-op.
    (dispose-context host)
    (is (= 4 (length order)))))

(test an-effect-disposer-is-idempotent
  (let ((host (make-host-context))
        (runs 0))
    (let ((dispose (context-effect host
                                   (lambda ()
                                     (lambda () (incf runs))))))
      (funcall dispose)
      (funcall dispose)
      (is (= 1 runs))
      (dispose-context host)
      (is (= 1 runs)))))

(test an-invalid-effect-is-refused
  (let ((host (make-host-context)))
    (signals invalid-effect-error
      (context-effect host (lambda () :not-a-disposer)))))

(test a-disposed-scope-refuses-new-effects
  (let* ((host (make-host-context))
         (child (context-extend host)))
    (dispose-context child)
    (signals inactive-effect-error
      (context-effect child (lambda () nil)))))

(test scoped-disposal-removes-provisions-and-listeners
  (let* ((host (make-host-context))
         (child (context-extend host :name "scoped" :share t))
         (root-seen 0)
         (child-seen 0))
    (context-provide child :inside :value)
    ;; A leaf entry scope is transparent to its realm.
    (is (eq :value (context-get host :inside)))
    (context-on host :probe (lambda (&rest arguments)
                              (declare (ignore arguments))
                              (incf root-seen)))
    (context-on child :probe (lambda (&rest arguments)
                               (declare (ignore arguments))
                               (incf child-seen)))
    (context-emit child :probe)
    (is (= 1 root-seen))
    (is (= 1 child-seen))
    (dispose-context child)
    (is (null (context-get host :inside :strict nil)))
    (context-emit host :probe)
    (is (= 2 root-seen))
    (is (= 1 child-seen))
    (is (eq :disposed (fiber-state (context-fiber child))))))

(test a-child-provision-does-not-remove-a-parent-provision
  (let* ((host (make-host-context))
         (child (context-extend host :name "child" :share t)))
    (context-provide host :shared :same)
    ;; The child claims the same name and value; the parent keeps its own
    ;; provision, and disposing the child must leave it in place.
    (context-provide child :shared :same)
    (dispose-context child)
    (is (eq :same (context-get host :shared)))))

(test disposing-a-parent-disposes-its-children
  (let* ((host (make-host-context))
         (child (context-extend host :name "child")))
    (dispose-context host)
    (is (eq :disposed (fiber-state (context-fiber host))))
    (is (eq :disposed (fiber-state (context-fiber child))))))

(test context-inject-runs-the-callback-in-a-scope-with-the-dependency
  (let* ((host (make-host-context))
         (cleaned 0)
         (seen nil))
    (context-provide host :dependency 7)
    (let ((fiber (context-inject
                  host (list :dependency)
                  (lambda (inner config)
                    (declare (ignore config))
                    (setf seen (context-get inner :dependency))
                    (context-effect inner
                                    (lambda ()
                                      (lambda () (incf cleaned))))))))
      (is (= 7 seen))
      (is (eq :active (fiber-state fiber)))
      (fiber-dispose fiber)
      (is (= 1 cleaned))
      (is (eq :disposed (fiber-state fiber))))))

(test context-inject-waits-for-a-missing-dependency
  (let* ((host (make-host-context))
         (ran nil)
         (fiber (context-inject host (list :absent)
                                (lambda (inner config)
                                  (declare (ignore config))
                                  (setf ran (context-get inner :absent))))))
    ;; Missing: the answer is pending and the body has not run.
    (is (eq :pending (fiber-state fiber)))
    (is (null ran))
    ;; Providing the name runs the body in the same scope.
    (context-provide host :absent 7)
    (is (eql 7 ran))
    (is (eq :active (fiber-state fiber)))
    ;; Withdrawing the provider unloads the body; a later provider runs it again.
    (setf ran nil)
    (context-set host :absent 8)
    (is (eql 8 ran))))

(test context-inject-reloads-when-its-provider-goes-away
  (let* ((host (make-host-context))
         (disposer (context-provide host :dependency :first))
         (seen '()))
    (let ((fiber (context-inject host '(:dependency)
                                 (lambda (inner config)
                                   (declare (ignore config))
                                   (push (context-get inner :dependency) seen)))))
      (is (eq :active (fiber-state fiber)))
      (is (equal '(:first) seen))
      ;; Dropping the provider withdraws the body; the record stays so a
      ;; returning provider runs the callback again in a fresh scope.
      (funcall disposer)
      (is (member (fiber-state fiber) '(:pending :disposed)))
      (context-provide host :dependency :second)
      (is (equal '(:second :first) seen)))))
