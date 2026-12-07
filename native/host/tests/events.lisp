;;;; events.lisp --- on/emit, ordering, listener disposal, waterfall, parallel

(in-package #:eikonal.harness.native.host/tests)

(in-suite host-suite)

(test on-and-emit-pass-the-arguments
  (let ((host (make-host-context))
        (received '()))
    (context-on host 'greet (lambda (who &rest more)
                              (push (cons who more) received)))
    (context-emit host 'greet "world" 1 2)
    (is (equal '(("world" 1 2)) received))))

(test event-names-normalize-to-keywords
  (let ((host (make-host-context))
        (calls 0))
    (context-on host 'mixed-name (lambda (&rest arguments)
                                   (declare (ignore arguments))
                                   (incf calls)))
    (context-emit host :mixed-name)
    (context-emit host 'mixed-name)
    (is (= 2 calls))
    ;; RH1.2: a string would intern arbitrary runtime text into the keyword package.
    (signals type-error (context-emit host "mixed-name"))))

(test a-prepended-listener-runs-first
  (let ((host (make-host-context))
        (order '()))
    (context-on host :order (lambda (&rest arguments)
                              (declare (ignore arguments))
                              (push :appended order)))
    (context-on host :order (lambda (&rest arguments)
                              (declare (ignore arguments))
                              (push :prepended order))
                :prepend t)
    (context-emit host :order)
    (is (equal '(:prepended :appended) (reverse order)))))

(test a-listener-disposer-removes-only-its-own-registration
  (let ((host (make-host-context))
        (calls 0))
    (let ((dispose (context-on host :tick (lambda (&rest arguments)
                                            (declare (ignore arguments))
                                            (incf calls)))))
      (context-emit host :tick)
      (funcall dispose)
      (context-emit host :tick)
      (funcall dispose)
      (is (= 1 calls)))))

(test a-listener-dies-with-its-scope
  (let* ((host (make-host-context))
         (child (context-extend host))
         (scoped 0)
         (root 0))
    (context-on child :tick (lambda (&rest arguments)
                              (declare (ignore arguments))
                              (incf scoped)))
    (context-on host :tick (lambda (&rest arguments)
                             (declare (ignore arguments))
                             (incf root)))
    (dispose-context child)
    (context-emit host :tick)
    (is (= 1 root))
    (is (= 0 scoped))))

(test once-disposes-itself-before-the-call
  (let ((host (make-host-context))
        (calls 0))
    (context-once host :tick (lambda (&rest arguments)
                               (declare (ignore arguments))
                               (incf calls)))
    (context-emit host :tick)
    (context-emit host :tick)
    (is (= 1 calls))))

(test waterfall-threads-the-return-value-through-next
  (let ((host (make-host-context)))
    (context-on host :number
                (lambda (value next)
                  (declare (ignore value))
                  (1+ (funcall next))))
    (context-on host :number
                (lambda (value next)
                  (declare (ignore value))
                  (* 2 (funcall next))))
    (is (= 11 (context-waterfall host :number 5
                                 (lambda (value next)
                                   (declare (ignore next))
                                   value))))))

(test waterfall-listener-can-veto-the-chain
  (let ((host (make-host-context))
        (inner-ran nil))
    (context-on host :number
                (lambda (value next)
                  (declare (ignore value next))
                  :vetoed))
    (is (eq :vetoed (context-waterfall host :number 1
                                       (lambda (value next)
                                         (declare (ignore value next))
                                         (setf inner-ran t)
                                         :inner))))
    (is (null inner-ran))))

(test waterfall-inner-continuation-receives-arguments
  (let ((host (make-host-context)))
    (is (equal '(1 2)
               (context-waterfall host :pair 1 2
                                  (lambda (a b next)
                                    (declare (ignore next))
                                    (list a b)))))))

(test parallel-runs-every-listener-and-aggregates-failures
  (let ((host (make-host-context))
        (ran '())
        (condition nil))
    (context-on host :work (lambda (&rest arguments)
                             (declare (ignore arguments))
                             (push :first ran)))
    (context-on host :work (lambda (&rest arguments)
                             (declare (ignore arguments))
                             (push :bad ran)
                             (error "listener failed")))
    (context-on host :work (lambda (&rest arguments)
                             (declare (ignore arguments))
                             (push :last ran)))
    (setf condition
          (handler-case (progn (context-parallel host :work) nil)
            (aggregate-error (caught) caught)))
    (is (equal '(:last :bad :first) ran))
    (is (typep condition 'aggregate-error))
    (is (= 1 (length (aggregate-error-errors condition))))))

(test serial-stops-at-the-first-non-nil-answer
  (let ((host (make-host-context))
        (calls '()))
    (context-on host :ask (lambda (&rest arguments)
                            (declare (ignore arguments))
                            (push :first calls)
                            nil))
    (context-on host :ask (lambda (&rest arguments)
                            (declare (ignore arguments))
                            (push :second calls)
                            :stop))
    (context-on host :ask (lambda (&rest arguments)
                            (declare (ignore arguments))
                            (push :third calls)
                            :never))
    (is (eq :stop (context-serial host :ask)))
    (is (equal '(:first :second) (reverse calls)))))

(test events-dispatch-answers-the-listeners
  (let ((host (make-host-context))
        (seen '()))
    (context-on host :direct (lambda (value) (push value seen)))
    (dolist (callback (events-dispatch (context-events host) :emit
                                       :direct (list 1) host))
      (funcall callback 1))
    (is (equal '(1) seen))
    (is (= 1 (length (events-listeners (context-events host) :direct))))))

(test the-listener-and-emitter-capabilities-are-the-context-operations
  (let ((host (make-host-context))
        (seen '()))
    (let ((listen (listener-capability host))
          (emit (emitter-capability host)))
      (let ((dispose (funcall listen :probe (lambda (value) (push value seen)))))
        (funcall emit :probe 1)
        (funcall dispose)
        (funcall emit :probe 2)))
    (is (equal '(1) seen))))

(test events-are-scoped-to-the-host
  (let ((first (make-host-context))
        (second (make-host-context))
        (calls 0))
    (context-on first :tick (lambda (&rest arguments)
                              (declare (ignore arguments))
                              (incf calls)))
    (context-emit second :tick)
    (is (= 0 calls))
    (context-emit first :tick)
    (is (= 1 calls))))

(test a-dispatching-filter-admits-only-the-listeners-it-names
  (let* ((host (make-host-context))
         (admitted (context-extend host :name "admitted"))
         (other (context-extend host :name "other"))
         (seen '())
         (carrier (context-extend
                   host
                   :name "carrier"
                   :filter (lambda (listener) (eq listener admitted)))))
    (context-on admitted :ping
                (lambda (&rest arguments)
                  (declare (ignore arguments))
                  (push :admitted seen)))
    (context-on other :ping
                (lambda (&rest arguments)
                  (declare (ignore arguments))
                  (push :other seen)))
    (context-emit carrier :ping)
    (is (equal '(:admitted) seen))
    ;; The un-filtered root dispatch still reaches both listeners: a filter
    ;; belongs to the scope it was stated on, not to the listeners.
    (setf seen '())
    (context-emit host :ping)
    (is (= 2 (length seen)))
    (dispose-context carrier)))

(test a-global-listener-bypasses-the-dispatching-filter
  (let* ((host (make-host-context))
         (tagged (context-extend host :name "tagged"))
         (seen '())
         (carrier (context-extend
                   host
                   :name "refusing"
                   :filter (lambda (listener)
                             (declare (ignore listener))
                             nil))))
    (context-on tagged :ping
                (lambda (&rest arguments)
                  (declare (ignore arguments))
                  (push :filtered seen)))
    (context-on tagged :ping
                (lambda (&rest arguments)
                  (declare (ignore arguments))
                  (push :global seen))
                :global t)
    (context-emit carrier :ping)
    (is (equal '(:global) seen))
    (dispose-context carrier)))

(test a-filter-is-inherited-by-a-child-scope-and-a-stated-one-replaces-it
  (let* ((host (make-host-context))
         (refusing (lambda (listener)
                     (declare (ignore listener))
                     nil))
         (filtered (context-extend host :name "filtered" :filter refusing))
         (inheriting (context-extend filtered :name "inheriting"))
         (replacing (context-extend filtered :name "replacing" :filter nil)))
    (is (eq refusing (context-filter filtered)))
    (is (eq refusing (context-filter inheriting)))
    (is (null (context-filter replacing)))))
