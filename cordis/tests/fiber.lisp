;;;; fiber.lisp --- fiber identity, lifecycle, and diagnostics

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defplugin fiber-plain-plugin () (ctx config)
  (declare (ignore ctx config))
  nil)

(defplugin fiber-dep-consumer (:inject '(fiber-dep)) (ctx config)
  (declare (ignore ctx config))
  nil)

(test fiber-identity-and-uids
  (with-root (root)
    (let ((first (context-plugin root 'fiber-plain-plugin))
          (second (context-plugin root 'fiber-plain-plugin)))
      (is (= 1 (fiber-uid first)))
      (is (= 2 (fiber-uid second)))
      (is (eq root (fiber-parent first)))
      (is (eq :active (fiber-state first)))
      (is (equal "fiber-plain-plugin" (fiber-name first)))
      (is (equal "root" (fiber-name (context-fiber root))))
      ;; both fibers share one runtime record keyed by the plugin callback
      (is (eq (fiber-runtime first) (fiber-runtime second)))
      (is (= 2 (length (dl-values
                        (plugin-runtime-fibers (registry-get (context-registry root)
                                                             'fiber-plain-plugin)))))))))

(test fiber-name-inherits-the-nearest-named-ancestor
  (with-root (root)
    (let* ((outer (context-plugin root 'fiber-plain-plugin))
           (inner nil))
      (setf inner (context-plugin (fiber-ctx outer)
                                  (lambda (child-ctx config)
                                    (declare (ignore child-ctx config))
                                    nil)))
      (is (equal "fiber-plain-plugin" (fiber-name inner))))))

;;; A fiber's class, not the presence of a runtime, decides how it is set up and
;;; whether config validation runs.  The two classes are what replaced a
;;; (NULL (FIBER-RUNTIME ...)) test, so they are worth asserting directly: if the
;;; constructors ever collapsed back into one class, the suite would otherwise
;;; still pass.

(test root-fibers-and-plugin-fibers-are-distinct-classes
  (with-root (root)
    (let ((root-fiber (context-fiber root))
          (plugin-fiber (context-plugin root 'fiber-plain-plugin)))
      (is (typep root-fiber 'fiber))
      (is (typep plugin-fiber 'fiber))
      (is (typep root-fiber 'cordis::root-fiber))
      (is (not (typep root-fiber 'cordis::plugin-fiber)))
      (is (typep plugin-fiber 'cordis::plugin-fiber))
      (is (not (typep plugin-fiber 'cordis::root-fiber)))
      ;; the runtime slot tracks the split without being what decides it
      (is (null (fiber-runtime root-fiber)))
      (is (not (null (fiber-runtime plugin-fiber)))))))

(test fiber-lifecycle-follows-its-dependencies
  (with-root (root)
    (let ((dispose-dep (context-provide root 'fiber-dep 1)))
      (let ((fiber (context-plugin root 'fiber-dep-consumer)))
        (is (eq :active (fiber-state fiber)))
        (is (equal ":0" (fiber-epoch fiber)))
        ;; releasing the service parks the dependent
        (funcall dispose-dep)
        (is (eq :pending (fiber-state fiber)))
        (is (eq :inactive (fiber-epoch fiber)))
        ;; providing it again wakes the dependent
        (context-provide root 'fiber-dep 2)
        (is (eq :active (fiber-state fiber)))))))

(test fiber-dispose-clears-uid-and-rejects-effects
  (with-root (root)
    (let ((fiber (context-plugin root 'fiber-plain-plugin)))
      (fiber-dispose fiber)
      (is (null (fiber-uid fiber)))
      (is (eq :disposed (fiber-state fiber)))
      (signals inactive-effect-error (fiber-assert-active fiber))
      (signals inactive-effect-error (fiber-effect fiber (lambda () nil)))
      ;; the runtime record is dropped once its last fiber goes away
      (is (null (registry-get (context-registry root) 'fiber-plain-plugin))))))

(test disposing-a-parked-fiber-releases-its-effects
  ;; A PENDING fiber never loaded, so its epoch already reads inactive and the
  ;; epoch drive is a no-op; an effect it owns — the kind an internal/plugin
  ;; observer registers — still has to run when the fiber is disposed, or the
  ;; disposer leaks along with the fiber.
  (with-root (root)
    (let ((released nil)
          (dispose-dep (context-provide root 'fiber-dep 1)))
      (let ((fiber (context-plugin root 'fiber-dep-consumer)))
        (funcall dispose-dep)
        (is (eq :pending (fiber-state fiber)))
        (fiber-effect fiber (lambda () (lambda () (setf released t))))
        (fiber-dispose fiber)
        (is (eq :disposed (fiber-state fiber)))
        (is (eq t released))))))

(test fiber-await-rethrows-startup-errors
  (with-root (root)
    (let ((fiber (context-plugin root
                                 (lambda (ctx config)
                                   (declare (ignore ctx config))
                                   (error "startup failed")))))
      (is (eq :failed (fiber-state fiber)))
      (is (not (null (fiber-error fiber))))
      (signals error (fiber-await fiber)))))

(test fiber-restart-reruns-the-plugin
  (with-root (root)
    (let ((runs 0))
      (let ((fiber (context-plugin root
                                   (lambda (ctx config)
                                     (declare (ignore ctx config))
                                     (incf runs)))))
        (is (= 1 runs))
        (fiber-restart fiber)
        (is (= 2 runs))
        (is (eq :active (fiber-state fiber)))))))

(test fiber-get-effects-reports-labels
  (with-root (root)
    (let ((fiber (context-plugin
                  root
                  (lambda (ctx config)
                    (declare (ignore config))
                    (context-effect ctx (lambda () nil) "inner")))))
      (is (equal '("inner")
                 (mapcar #'effect-meta-label (fiber-get-effects fiber))))
      ;; the plugin ownership effect lives on the parent fiber
      (is (member "ctx.plugin()"
                  (mapcar #'effect-meta-label
                          (fiber-get-effects (context-fiber root)))
                  :test #'equal)))))

(test fiber-get-effects-nests-nested-registrations
  (with-root (root)
    (let ((fiber (context-plugin
                  root
                  (lambda (ctx config)
                    (declare (ignore config))
                    (context-effect
                     ctx
                     (lambda ()
                       ;; registered while the outer effect runs, so it is
                       ;; reported as a child of the outer effect
                       (context-on ctx "fiber-nested"
                                   (lambda (&rest args)
                                     (declare (ignore args))
                                     nil)))
                     "outer")))))
      (let* ((outer (find "outer" (fiber-get-effects fiber)
                          :key #'effect-meta-label
                          :test #'equal)))
        (is (not (null outer)))
        (is (= 1 (length (effect-meta-children outer))))
        (is (search "fiber-nested"
                    (effect-meta-label (first (effect-meta-children outer)))))))))

(test internal-status-reports-every-transition
  (with-root (root)
    (let ((transitions '()))
      (context-on root 'internal/status
                  (lambda (fiber old-state)
                    (declare (ignore fiber))
                    (push old-state transitions)))
      (let ((dispose-dep (context-provide root 'fiber-dep 1)))
        (let ((fiber (context-plugin root 'fiber-dep-consumer)))
          (is (eq :active (fiber-state fiber)))
          ;; pending -> loading -> active
          (is (equal '(:pending :loading) (reverse transitions)))
          (setf transitions '())
          (funcall dispose-dep)
          (is (eq :pending (fiber-state fiber)))
          ;; active -> unloading -> pending, because only the dependency went
          ;; away; the fiber itself is still alive
          (is (equal '(:active :unloading) (reverse transitions))))))))

(test a-throwing-status-observer-does-not-freeze-the-fiber
  ;; An `internal/status` observer runs outside any handler-case, so one of them
  ;; can throw out of the middle of a transition.  The driver's in-flight marker
  ;; must be released anyway.  Otherwise the fiber stays marked as transitioning,
  ;; a later epoch change is recorded but never driven, and the fiber is stuck in
  ;; whatever state it was interrupted in.
  (with-root (root)
    (let ((armed nil)
          (fiber nil))
      (context-on root 'internal/status
                  (lambda (subject old-state)
                    (declare (ignore subject))
                    (when (and armed (eq old-state :active))
                      (error "status observer failed"))))
      (let ((dispose-dep (context-provide root 'fiber-dep 1)))
        (setf fiber (context-plugin root 'fiber-dep-consumer))
        (is (eq :active (fiber-state fiber)))
        ;; the observer now breaks the unload on its way out of :active
        (setf armed t)
        (signals error (funcall dispose-dep))
        (setf armed nil)
        ;; the transition was cut short half-way, not completed
        (is (eq :unloading (fiber-state fiber)))
        ;; providing the service again has to be able to drive the fiber: it
        ;; loads instead of staying parked mid-transition
        (context-provide root 'fiber-dep 2)
        (is (eq :active (fiber-state fiber)))))))

(test fiber-update-defers-config-while-the-fiber-cannot-activate
  ;; Config resolution may read injected services, so an update on a pending
  ;; fiber is recorded and applied when the fiber can activate.
  (with-root (root)
    (let ((fiber (context-plugin root 'fiber-dep-consumer)))
      (is (eq :pending (fiber-state fiber)))
      (fiber-update fiber '(:deferred 1))
      (is (eq :pending (fiber-state fiber)))
      (is (equal '(:deferred 1) (fiber-raw-config fiber)))
      (is (null (fiber-error fiber)))
      (context-provide root 'fiber-dep 1)
      (is (eq :active (fiber-state fiber)))
      (is (equal '(:deferred 1) (fiber-config fiber))))))

(test fiber-unload-releases-effects-in-reverse-order
  (with-root (root)
    (let ((order '()))
      (let ((fiber (context-plugin
                    root
                    (lambda (ctx config)
                      (declare (ignore config))
                      (context-effect ctx (lambda () (lambda () (push :first order))))
                      (context-effect ctx (lambda () (lambda () (push :second order))))))))
        (is (null order))
        (fiber-dispose fiber)
        ;; PUSH reverses, so reading the run order back needs a REVERSE
        (is (equal '(:second :first) (reverse order)))))))
(test disposing-the-root-is-terminal
  ;; The root used to "dispose" by restarting its services, leaving it active and
  ;; able to accept fresh effects forever.  A co-resident host that boots and
  ;; tears down trees (an editor's chat backend) needs a terminal state.
  (let ((root (make-context)))
    (fiber-dispose (context-fiber root))
    (is (null (fiber-uid (context-fiber root))))
    (is (eq :disposed (fiber-state (context-fiber root))))
    (signals inactive-effect-error
      (context-effect root (lambda () nil)))))
