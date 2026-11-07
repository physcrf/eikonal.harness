;;;; events.lisp --- dispatch modes, listeners, and built-in hooks

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defvar *events-plugin-hits* 0
  "Counts deliveries observed by EVENTS-LISTENER-PLUGIN.")

(defplugin events-listener-plugin () (ctx config)
  (declare (ignore config))
  (context-on ctx 'events-topic
              (lambda (&rest args)
                (declare (ignore args))
                (incf *events-plugin-hits*))))

(test emit-delivers-in-registration-order
  (with-root (root)
    (let ((order '()))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (push :first order)))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (push :second order)))
      (context-emit root 'events-topic)
      (is (equal '(:first :second) (reverse order))))))

(test emit-passes-the-argument-list
  (with-root (root)
    (let ((received nil))
      (context-on root 'events-topic (lambda (a b) (setf received (list a b))))
      (context-emit root 'events-topic 1 2)
      (is (equal '(1 2) received)))))

(test prepend-runs-first
  (with-root (root)
    (let ((order '()))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (push :normal order)))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (push :prepended order))
                  :prepend t)
      (context-emit root 'events-topic)
      (is (equal '(:prepended :normal) (reverse order))))))

(test once-fires-a-single-time
  (with-root (root)
    (let ((count 0))
      (context-once root 'events-topic
                    (lambda (&rest args) (declare (ignore args)) (incf count)))
      (context-emit root 'events-topic)
      (context-emit root 'events-topic)
      (is (= 1 count)))))

(test listener-disposer-removes-the-listener
  (with-root (root)
    (let ((count 0))
      (let ((dispose (context-on root 'events-topic
                                 (lambda (&rest args)
                                   (declare (ignore args))
                                   (incf count)))))
        (context-emit root 'events-topic)
        (is (= 1 count))
        ;; The returned disposer is an effect wrapper; like the original's, it
        ;; reports nothing for a synchronous teardown.  What matters is that
        ;; delivery stops and calling it again stays a no-op.
        (funcall dispose)
        (context-emit root 'events-topic)
        (is (= 1 count))
        (funcall dispose)
        (context-emit root 'events-topic)
        (is (= 1 count))))))

(test a-disposer-takes-back-only-its-own-registration
  ;; The same callback registered twice owns two listeners.  The original splices
  ;; out the first match, so one disposer must leave the other registration
  ;; delivering; removing every match would silence a listener its caller still
  ;; holds.
  (with-root (root)
    (let ((count 0))
      (flet ((listener (&rest args) (declare (ignore args)) (incf count)))
        (let ((first (context-on root 'events-topic #'listener)))
          (context-on root 'events-topic #'listener)
          (context-emit root 'events-topic)
          (is (= 2 count))
          (funcall first)
          (context-emit root 'events-topic)
          (is (= 3 count)))))))

(test listeners-are-released-with-their-fiber
  (with-root (root)
    (setf *events-plugin-hits* 0)
    (let ((fiber (context-plugin root 'events-listener-plugin)))
      (context-emit root 'events-topic)
      (is (= 1 *events-plugin-hits*))
      (fiber-dispose fiber)
      (context-emit root 'events-topic)
      (is (= 1 *events-plugin-hits*)))))

(test bail-stops-at-the-first-non-nil-result
  (with-root (root)
    (let ((calls '()))
      (context-on root 'events-topic (lambda () (push :first calls) :stop))
      (context-on root 'events-topic (lambda () (push :second calls) nil))
      (is (eq :stop (context-bail root 'events-topic)))
      (is (equal '(:first) (reverse calls))))))

(test serial-stops-at-the-first-non-nil-result
  (with-root (root)
    (let ((calls '()))
      (context-on root 'events-topic (lambda () (push :first calls) nil))
      (context-on root 'events-topic (lambda () (push :second calls) :stop))
      (context-on root 'events-topic (lambda () (push :third calls) nil))
      (is (eq :stop (context-serial root 'events-topic)))
      (is (equal '(:first :second) (reverse calls))))))

(test serial-returns-nil-when-nothing-bails
  (with-root (root)
    (context-on root 'events-topic (lambda () nil))
    (is (null (context-serial root 'events-topic)))))

(test parallel-runs-every-listener-then-aggregates-errors
  (with-root (root)
    (let ((ran nil))
      (context-on root 'events-topic
                  (lambda () (error "listener failed")))
      (context-on root 'events-topic (lambda () (setf ran t)))
      (signals aggregate-error (context-parallel root 'events-topic))
      (is (eq t ran)))))

(test waterfall-delegates-the-result
  (with-root (root)
    ;; A listener wraps the value produced by the rest of the chain.  The
    ;; continuation takes no arguments: a waterfall cannot replace downstream
    ;; arguments, only the value that flows back through `next`.
    (context-on root 'events-topic
                (lambda (value next)
                  (declare (ignore value))
                  (1+ (funcall next))))
    (is (= 6 (context-waterfall root 'events-topic 5
                                (lambda (value next)
                                  (declare (ignore next))
                                  value))))))

(test waterfall-inner-continuation-receives-the-arguments
  (with-root (root)
    (is (equal '(1 2)
               (context-waterfall root 'events-topic 1 2
                                  (lambda (a b next)
                                    (declare (ignore next))
                                    (list a b)))))))

(test waterfall-listener-can-veto-the-chain
  (with-root (root)
    (let ((inner-ran nil))
      (context-on root 'events-topic
                  (lambda (value next)
                    (declare (ignore value next))
                    :vetoed))
      (is (eq :vetoed (context-waterfall root 'events-topic 5
                                         (lambda (value next)
                                           (declare (ignore value next))
                                           (setf inner-ran t)
                                           :inner))))
      (is (null inner-ran)))))

(test waterfall-prepended-listener-runs-outermost
  (with-root (root)
    (let ((order '()))
      (context-on root 'events-topic
                  (lambda (value next)
                    (declare (ignore value))
                    (push :normal order)
                    (1+ (funcall next))))
      (context-on root 'events-topic
                  (lambda (value next)
                    (declare (ignore value))
                    (push :prepended order)
                    (1+ (funcall next)))
                  :prepend t)
      (is (= 2 (context-waterfall root 'events-topic 0
                                  (lambda (value next)
                                    (declare (ignore next))
                                    value))))
      (is (equal '(:prepended :normal) (reverse order))))))

(test global-listener-bypasses-the-context-filter
  (with-root (root)
    (let ((filtered 0)
          (global 0))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (incf filtered)))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (incf global))
                  :global t)
      (let ((scoped (context-extend root
                                    :filter (lambda (hook-ctx)
                                              (declare (ignore hook-ctx))
                                              nil))))
        (context-emit scoped 'events-topic)
        (is (= 0 filtered))
        (is (= 1 global))))))

(test context-filter-selects-listeners
  (with-root (root)
    (let ((seen 0))
      (context-on root 'events-topic
                  (lambda (&rest args) (declare (ignore args)) (incf seen)))
      (let ((scoped (context-extend root
                                    :filter (lambda (hook-ctx)
                                              (declare (ignore hook-ctx))
                                              t))))
        (context-emit scoped 'events-topic)
        (is (= 1 seen))))))

(test internal-dispatch-is-observable
  (with-root (root)
    (let ((observed nil))
      (context-on root 'internal/dispatch
                  (lambda (mode name args this-ctx)
                    (declare (ignore args this-ctx))
                    (when (eq name 'events-topic)
                      (setf observed (list mode name)))))
      (context-emit root 'events-topic)
      (is (equal '(:emit events-topic) observed)))))

(test internal-events-do-not-recurse-into-internal-dispatch
  (with-root (root)
    (let ((count 0))
      (context-on root 'internal/dispatch
                  (lambda (&rest args)
                    (declare (ignore args))
                    (incf count)))
      ;; internal/dispatch itself must not trigger another diagnostic dispatch
      (context-emit root 'internal/plugin nil)
      (is (= 0 count)))))

(test plugin-can-observe-its-own-config-updates
  (with-root (root)
    (let ((seen nil))
      (let ((fiber (context-plugin
                    root
                    (lambda (ctx config)
                      (declare (ignore config))
                      (context-on ctx 'internal/update
                                  (lambda (new-config no-save next)
                                    (declare (ignore no-save))
                                    (setf seen new-config)
                                    (funcall next)))))))
        (is (eq :active (fiber-state fiber)))
        (fiber-update fiber '(:level 3))
        (is (equal '(:level 3) seen))
        (is (equal '(:level 3) (fiber-config fiber)))
        (is (eq :active (fiber-state fiber)))))))

(test internal-update-listener-is-released-with-its-fiber
  (with-root (root)
    (let ((calls 0))
      (let ((fiber (context-plugin
                    root
                    (lambda (ctx config)
                      (declare (ignore config))
                      (context-on ctx 'internal/update
                                  (lambda (new-config no-save next)
                                    (declare (ignore new-config no-save))
                                    (incf calls)
                                    (funcall next)))))))
        (fiber-update fiber '(:level 1))
        (is (= 1 calls))
        (fiber-dispose fiber)
        ;; updating a disposed fiber is rejected, so no further delivery
        (signals inactive-effect-error (fiber-update fiber '(:level 2)))
        (is (= 1 calls))))))
