;;;; scope.lisp --- scope identity, the parent chain, and event routing

(in-package #:eikonal.harness.core.scope/tests)

(in-suite scope-suite)

(defclass veto-base ()
  ((asked :initform nil :accessor veto-base-asked))
  (:documentation
   "A subject whose own filter vetoes every listener.

The original's base is an object literal with a symbol-keyed filter method that
records its receiver.  Here the filter is a SCOPE-BASE-ADMITS-P method, whose
receiver is the generic function's first argument — the same relation the
original's `baseFilter.call(base, ctx)' establishes."))

(defmethod scope-base-admits-p ((base veto-base) listener-ctx)
  (declare (ignore listener-ctx))
  (setf (veto-base-asked base) t)
  nil)

;;; ---------------------------------------------------------------------------
;;; create-scope
;;; ---------------------------------------------------------------------------

(test a-scope-tags-its-context-and-derived-contexts-nearest-tag-winning
  (let* ((ctx (make-context))
         (outer-key (fresh-key :name "outer"))
         (inner-key (fresh-key :name "inner"))
         (outer (mint-scope ctx outer-key))
         (inner (create-scope (scope-ctx outer) inner-key)))
    (is (null (scope-of ctx)))
    (is (eq outer-key (scope-of (scope-ctx outer))))
    (is (eq outer-key (scope-of (context-extend (scope-ctx outer)))))
    (is (eq inner-key (scope-of (scope-ctx inner))))
    (scope-dispose inner)
    (scope-dispose outer)))

(test a-scope-is-usable-as-soon-as-it-is-minted
  (let* ((ctx (make-context))
         (events '())
         (scope nil))
    ;; The original mints the scope inside a plugin body and registers through
    ;; it before awaiting the backing fiber.  CONTEXT-PLUGIN runs a plugin body
    ;; before returning, so the registration below happens in the same window.
    (context-plugin ctx (lambda (inner config)
                          (declare (ignore config))
                          (setf scope (create-scope inner (fresh-key :name "sync")))
                          (context-effect (scope-ctx scope)
                                          (lambda ()
                                            (lambda () (push :disposed events))))
                          (push :registered events)))
    (is (equal '(:registered) (reverse events)))
    (scope-dispose scope)
    (is (equal '(:registered :disposed) (reverse events)))))

(test disposal-is-idempotent-and-the-raw-disposer-may-run-first
  (let* ((ctx (make-context))
         (scope (mint-scope ctx (fresh-key :name "quiescence")))
         (finished 0))
    (context-effect (scope-ctx scope)
                    (lambda () (lambda () (incf finished))))
    ;; The original races a promise-returning disposer against its public one
    ;; and awaits the shared completion; a synchronous teardown has one
    ;; observable contract left, that it happens exactly once.
    (scope-raw-dispose scope)
    (scope-dispose scope)
    (scope-dispose scope)
    (is (= 1 finished))))

(test the-raw-disposer-nests-in-an-ordered-composite-effect
  (let* ((ctx (make-context))
         (order '())
         (dispose nil))
    (context-plugin ctx (lambda (inner config)
                          (declare (ignore config))
                          (setf dispose
                                (context-effect
                                 inner
                                 (lambda ()
                                   (let ((scope (create-scope inner (fresh-key :name "nested"))))
                                     (context-effect (scope-ctx scope)
                                                     (lambda ()
                                                       (lambda () (push :scope order))))
                                     (list (lambda () (push :outer order))
                                           (lambda () (scope-raw-dispose scope))
                                           (lambda () (push :inner order)))))
                                 "test.ordered"))))
    (funcall dispose)
    ;; The disposers run in reverse registration order, so the scope is torn down
    ;; between the two plain disposers; PUSH reverses, so reading the run order
    ;; back needs a REVERSE.
    (is (equal '(:inner :scope :outer) (reverse order)))))

;;; ---------------------------------------------------------------------------
;;; scopeTarget
;;; ---------------------------------------------------------------------------

(test a-carrier-routes-scoped-listeners-by-key-and-untagged-ones-globally
  (let* ((ctx (make-context))
         (key-a (fresh-key :name "A"))
         (key-b (fresh-key :name "B"))
         (scope-a (mint-scope ctx key-a))
         (scope-b (mint-scope ctx key-b))
         (heard '()))
    (context-on ctx 'scope-test/ping
                (lambda (value) (push (format nil "global:~a" value) heard)))
    (context-on (scope-ctx scope-a) 'scope-test/ping
                (lambda (value) (push (format nil "A:~a" value) heard)))
    (context-on (scope-ctx scope-b) 'scope-test/ping
                (lambda (value) (push (format nil "B:~a" value) heard)))

    (context-emit (scope-target ctx ctx key-a) 'scope-test/ping "a")
    (context-emit (scope-target ctx ctx key-b) 'scope-test/ping "b")
    (context-emit (scope-target ctx ctx nil) 'scope-test/ping "none")

    (is (equal '("global:a" "A:a" "global:b" "B:b" "global:none") (reverse heard)))
    (scope-dispose scope-a)
    (scope-dispose scope-b)))

(test a-carrier-preserves-the-base-filter
  (let* ((ctx (make-context))
         (key (fresh-key :name "A"))
         (scope (mint-scope ctx key))
         (heard '())
         (base (make-instance 'veto-base)))
    (context-on ctx 'scope-test/ping (lambda (value) (push value heard)))
    (context-on (scope-ctx scope) 'scope-test/ping (lambda (value) (push value heard)))

    (context-emit (scope-target ctx base key) 'scope-test/ping "vetoed")
    (is (null heard))
    (is (veto-base-asked base))

    ;; A context is the other base kind whose filter the original reads, and it
    ;; contributes that filter as it stands.
    (context-emit (scope-target ctx (context-extend
                                     ctx
                                     :filter (lambda (listener-ctx)
                                               (declare (ignore listener-ctx))
                                               nil))
                                key)
                  'scope-test/ping "vetoed")
    (is (null heard))
    (scope-dispose scope)))

(test a-global-listener-keeps-cordis-global-semantics
  (let* ((ctx (make-context))
         (scope (mint-scope ctx (fresh-key :name "A")))
         (heard '()))
    (context-on (scope-ctx scope) 'scope-test/ping
                (lambda (value) (push value heard))
                :global t)
    (context-emit (scope-target ctx ctx (fresh-key :name "other")) 'scope-test/ping "foreign")
    (context-emit (scope-target ctx ctx nil) 'scope-test/ping "none")
    (is (equal '("foreign" "none") (reverse heard)))
    (scope-dispose scope)))

(test a-carrier-is-tracked-separately-from-its-subject
  (let* ((ctx (make-context))
         (key (fresh-key :name "key"))
         (subject (list :value 1))
         (carrier (scope-target ctx subject key)))
    (is (context-p carrier))
    (is (is-scope-carrier carrier))
    (is (eq key (carrier-key-of carrier)))
    (is (not (is-scope-carrier subject)))
    (is (null (carrier-key-of subject)))
    ;; The subject's own properties stay behind the carrier, as the original's
    ;; brand-only type does.
    (is (not (eq carrier subject)))))

;;; ---------------------------------------------------------------------------
;;; The scope parent chain
;;; ---------------------------------------------------------------------------

(test the-parent-chain-links-at-mint-walks-to-the-root-and-rejects-cycles
  (let* ((ctx (make-context))
         (preset (fresh-key :kind "preset"))
         (agent (fresh-key :kind "agent")))
    (create-scope ctx preset)
    (create-scope ctx agent :parent preset)

    (is (eq preset (scope-parent-of agent)))
    (is (null (scope-parent-of preset)))
    (is (eq agent (first (scope-chain-of agent))))
    (is (eq preset (second (scope-chain-of agent))))
    (is (null (scope-chain-of nil)))
    (is (signalled-with "cycle" (lambda () (bind-scope-parent preset agent))))
    (is (signalled-with "cycle" (lambda () (bind-scope-parent preset preset))))))

(test only-the-binding-held-by-the-original-binder-re-links
  (let* ((ctx (make-context))
         (preset-a (fresh-key :id "a"))
         (preset-b (fresh-key :id "b"))
         (agent (fresh-key :id "agent")))
    (create-scope ctx preset-a)
    (create-scope ctx preset-b)
    (let ((binding (bind-scope-parent agent preset-a)))
      (create-scope ctx agent)

      ;; A bound key cannot be re-bound from the outside; only the binding moves
      ;; it.
      (is (signalled-with "already bound" (lambda () (bind-scope-parent agent preset-b))))
      (funcall binding preset-b)

      (is (eq agent (first (scope-chain-of agent))))
      (is (eq preset-b (second (scope-chain-of agent))))

      ;; The rebind keeps the cycle check: a parent may not adopt its ancestor.
      (let ((child (fresh-key :id "child")))
        (bind-scope-parent child agent)
        (is (signalled-with "cycle" (lambda () (funcall binding child))))))))

(test an-ancestor-tag-admits-a-descendant-dispatch-never-the-reverse
  (let* ((ctx (make-context))
         (preset (fresh-key :kind "preset"))
         (agent (fresh-key :kind "agent"))
         (other (fresh-key :kind "other-preset"))
         (preset-scope (create-scope ctx preset))
         (agent-scope (create-scope ctx agent :parent preset))
         (other-scope (create-scope ctx other))
         (seen '()))
    (context-on ctx 'probe/event (lambda () (push "untagged" seen)))
    (context-on (scope-ctx preset-scope) 'probe/event (lambda () (push "preset" seen)))
    (context-on (scope-ctx agent-scope) 'probe/event (lambda () (push "agent" seen)))
    (context-on (scope-ctx other-scope) 'probe/event (lambda () (push "other" seen)))

    ;; Dispatch at the AGENT key: its own tag and its ancestor's admit, a
    ;; sibling root does not.
    (context-emit (scope-target ctx ctx agent) 'probe/event)
    (is (equal '("agent" "preset" "untagged") (sort (copy-list seen) #'string<)))

    ;; Dispatch at the PRESET key: the agent-tagged listener sits BELOW the
    ;; dispatch key and stays excluded — events flow up the chain, not down.
    (setf seen '())
    (context-emit (scope-target ctx ctx preset) 'probe/event)
    (is (equal '("preset" "untagged") (sort (copy-list seen) #'string<)))))
