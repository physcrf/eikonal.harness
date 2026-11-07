;;;; reflect.lisp --- service resolution, accessors, mixins, notification

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defplugin reflect-gated-consumer (:inject '(reflect-gate)) (ctx config)
  (declare (ignore ctx config))
  nil)

(defplugin reflect-missing-reader () (ctx config)
  (declare (ignore config))
  (context-get ctx 'reflect-missing))

(defplugin reflect-inherited-reader () (ctx config)
  "Read a name this plugin never declared, so the lookup walks to its parent."
  (declare (ignore config))
  (context-get ctx 'reflect-inherited))

(test provide-then-get
  (with-root (root)
    (context-provide root 'reflect-number 42)
    (is (= 42 (context-get root 'reflect-number)))
    (is (= 42 (reflect-get (context-reflect root) root 'reflect-number)))))

(test get-unprovided-returns-nil-on-the-root
  (with-root (root)
    (is (null (context-get root 'reflect-absent)))
    (is (null (reflect-get (context-reflect root) root 'reflect-absent)))))

(test get-unprovided-signals-under-a-plugin
  ;; a plugin context has a runtime, so an unresolved read is an error rather
  ;; than NIL
  (with-root (root)
    (let ((fiber (context-plugin root 'reflect-missing-reader)))
      (is (eq :failed (fiber-state fiber)))
      (signals cannot-get-error (fiber-await fiber)))))

(test a-plugin-reads-an-ancestor-service-it-did-not-inject
  ;; A provide has to reach the providing fiber's own store, not only the cache
  ;; that fiber fills from its injects: the lookup a context does for a name it
  ;; never declared walks those stores, so a plugin reading one it did not inject
  ;; finds it only if the provide published it there.
  (with-root (root)
    (context-provide root 'reflect-inherited 7)
    (let ((fiber (context-plugin root 'reflect-inherited-reader)))
      (is (eq :active (fiber-state fiber))))))

(test duplicate-provide-signals
  (with-root (root)
    (context-provide root 'reflect-dup 1)
    (signals duplicate-service-error (context-provide root 'reflect-dup 2))
    ;; the original registration is intact
    (is (= 1 (context-get root 'reflect-dup)))))

(test set-overwrites-only-from-the-providing-fiber
  (with-root (root)
    (context-provide root 'reflect-value 1)
    (is (eq t (context-set root 'reflect-value 2)))
    (is (= 2 (context-get root 'reflect-value)))
    (signals cannot-set-error (context-set root 'reflect-absent 3))
    ;; a service provided by a plugin belongs to that fiber
    (let ((fiber (context-plugin
                  root
                  (lambda (ctx config)
                    (declare (ignore config))
                    (context-provide ctx 'reflect-owned 1)))))
      (is (eq :active (fiber-state fiber)))
      (signals cannot-set-error (context-set root 'reflect-owned 9)))))

(test availability-predicate-gates-dependents
  (with-root (root)
    (let ((available nil))
      (context-provide root 'reflect-gate 1
                       (lambda (ctx) (declare (ignore ctx)) available))
      (let ((fiber (context-plugin root 'reflect-gated-consumer)))
        (is (eq :pending (fiber-state fiber)))
        (setf available t)
        (reflect-notify (context-reflect root) root '(reflect-gate))
        (is (eq :active (fiber-state fiber)))
        ;; flipping it back parks the dependent again
        (setf available nil)
        (reflect-notify (context-reflect root) root '(reflect-gate))
        (is (eq :pending (fiber-state fiber)))))))

(test the-availability-predicate-sees-the-reading-context
  ;; The original calls a service's check with `this` rebound to the reading
  ;; context, which is what lets a service answer per dependent; the port passes
  ;; that context as the predicate's argument.
  (with-root (root)
    (let ((asked '()))
      (context-provide root 'reflect-gate 1
                       (lambda (ctx) (push ctx asked) t))
      (let ((fiber (context-plugin root 'reflect-gated-consumer)))
        (is (eq :active (fiber-state fiber)))
        ;; the predicate was asked about the dependent's own context
        (is (member (fiber-ctx fiber) asked))))))

(test accessor-get-and-set
  (with-root (root)
    (let ((store 2))
      (context-accessor root 'reflect-doubled
                        (lambda (ctx)
                          (declare (ignore ctx))
                          (* 2 store))
                        (lambda (value ctx)
                          (declare (ignore ctx))
                          (setf store (/ value 2))
                          t))
      (is (= 4 (context-get root 'reflect-doubled)))
      (is (eq t (context-set root 'reflect-doubled 10)))
      (is (= 5 store))
      (is (= 10 (context-get root 'reflect-doubled))))))

(test read-only-accessor-rejects-writes
  (with-root (root)
    (context-accessor root 'reflect-read-only
                      (lambda (ctx)
                        (declare (ignore ctx))
                        :constant))
    (is (eq :constant (context-get root 'reflect-read-only)))
    (is (null (context-set root 'reflect-read-only :other)))
    (is (eq :constant (context-get root 'reflect-read-only)))))

(test accessor-conflicts-with-a-declared-name
  (with-root (root)
    (context-provide root 'reflect-taken 1)
    (signals duplicate-property-error
      (context-accessor root 'reflect-taken (lambda (ctx)
                                             (declare (ignore ctx))
                                             nil)))))

(test accessor-is-removed-with-its-fiber
  (with-root (root)
    (let ((fiber (context-plugin
                  root
                  (lambda (ctx config)
                    (declare (ignore config))
                    (context-accessor ctx 'reflect-scoped-accessor
                                      (lambda (inner)
                                        (declare (ignore inner))
                                        :scoped))))))
      (is (eq :scoped (context-get root 'reflect-scoped-accessor)))
      (fiber-dispose fiber)
      (is (null (context-get root 'reflect-scoped-accessor))))))

(test mixin-exposes-service-members
  (with-root (root)
    (let ((table (make-hash-table :test 'equal)))
      (setf (gethash 'reflect-member table) "mixed-in")
      (context-provide root 'reflect-bag table)
      (context-mixin root 'reflect-bag '((reflect-member . reflect-mixed)))
      (is (equal "mixed-in" (context-get root 'reflect-mixed))))))

(test notify-refreshes-dependent-fibers
  (with-root (root)
    (context-provide root 'reflect-gate 1)
    (let ((fiber (context-plugin root 'reflect-gated-consumer)))
      (is (eq :active (fiber-state fiber)))
      ;; a name a dependent requires reports that dependent's fiber
      (is (not (null (reflect-notify (context-reflect root)
                                     root '(reflect-gate)))))
      ;; an unrelated name refreshes nothing
      (is (null (reflect-notify (context-reflect root)
                                root '(reflect-unrelated)))))))

(test internal-service-notification-respects-the-isolation-scope
  ;; REFLECT-NOTIFY announces a service change on a context carrying the scope
  ;; filter, so only listeners whose own context resolves that name the same
  ;; way observe it.
  (with-root (root)
    (let ((plain 0)
          (isolated 0))
      (context-on root 'internal/service
                  (lambda (name value)
                    (declare (ignore name value))
                    (incf plain)))
      (let ((scoped (context-isolate root 'reflect-scope-probe)))
        (context-on scoped 'internal/service
                    (lambda (name value)
                      (declare (ignore name value))
                      (incf isolated)))
        ;; a provider inside the isolated scope announces to that scope only
        (context-provide scoped 'reflect-scope-probe 1)
        (is (= 1 isolated))
        (is (= 0 plain))
        ;; a provider outside it announces to the root scope only
        (context-provide root 'reflect-scope-probe 2)
        (is (= 1 isolated))
        (is (= 1 plain))))))

(test isolated-provider-does-not-leak-to-the-parent
  (with-root (root)
    (let* ((label (gensym "SCOPE"))
           (scoped (context-isolate root 'reflect-gate label)))
      (context-provide scoped 'reflect-gate 1)
      (context-provide root 'reflect-gate 2)
      (is (= 1 (context-get scoped 'reflect-gate)))
      (is (= 2 (context-get root 'reflect-gate))))))

(test property-failures-carry-a-code-and-the-offending-name
  ;; the original throws Errors carrying a code only for INACTIVE_EFFECT and
  ;; plain message strings everywhere else; here every property failure is a
  ;; condition, so a caller can dispatch on the code instead of the message
  (with-root (root)
    (context-provide root 'reflect-coded 1)
    (let ((duplicate (catch-cordis-error
                      (lambda ()
                        (context-provide root 'reflect-coded 2))))
          (unprovided (catch-cordis-error
                       (lambda ()
                         (context-set root 'reflect-unprovided 1))))
          (taken (catch-cordis-error
                  (lambda ()
                    (context-accessor root 'reflect-coded
                                      (lambda (ctx)
                                        (declare (ignore ctx))
                                        nil))))))
      (is (typep duplicate 'duplicate-service-error))
      (when duplicate
        (is (eq :duplicate-service (cordis-error-code duplicate)))
        (is (eq 'reflect-coded (property-error-name duplicate))))
      (is (typep unprovided 'cannot-set-error))
      (when unprovided
        (is (eq :cannot-set (cordis-error-code unprovided)))
        (is (eq 'reflect-unprovided (property-error-name unprovided)))
        (is (equal "without provide" (cannot-set-error-reason unprovided))))
      (is (typep taken 'duplicate-property-error))
      (when taken
        (is (eq :duplicate-property (cordis-error-code taken)))
        (is (eq :service (duplicate-property-error-kind taken)))))))
