;;;; effect.lisp --- reversible registrations

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defplugin effect-plain-plugin () (ctx config)
  (declare (ignore ctx config))
  nil)

(test effect-single-disposer-runs-once
  (with-root (root)
    (let ((count 0))
      (let ((dispose (context-effect root (lambda () (lambda () (incf count))))))
        (is (= 0 count))
        (funcall dispose)
        (is (= 1 count))
        ;; calling the disposer twice is a no-op
        (funcall dispose)
        (is (= 1 count))))))

(test effect-nil-body-registers-nothing
  (with-root (root)
    (let ((dispose (context-effect root (lambda () nil))))
      (is (functionp dispose))
      (funcall dispose))))

(test effect-list-runs-in-reverse-registration-order
  (with-root (root)
    (let ((order '()))
      (let ((dispose (context-effect
                      root
                      (lambda ()
                        (list (lambda () (push :first order))
                              (lambda () (push :second order)))))))
        (funcall dispose)
        ;; PUSH reverses, so reading the run order back needs a REVERSE
        (is (equal '(:second :first) (reverse order)))))))

(test effect-nil-elements-in-a-list-are-skipped
  (with-root (root)
    (let ((count 0))
      (let ((dispose (context-effect
                      root
                      (lambda ()
                        (list nil
                              (lambda () (incf count))
                              nil)))))
        (funcall dispose)
        (is (= 1 count))))))

(test effect-rejects-unsupported-results
  (with-root (root)
    (signals invalid-effect-error (context-effect root (lambda () 42)))
    (signals invalid-effect-error (context-effect root (lambda () :keyword)))
    (signals invalid-effect-error
      (context-effect root (lambda () (list (lambda () nil) 42))))))

(test effect-requires-an-active-fiber
  (with-root (root)
    (let ((fiber (context-plugin root 'effect-plain-plugin)))
      (fiber-dispose fiber)
      (signals inactive-effect-error (fiber-effect fiber (lambda () nil))))))

(test effect-released-when-its-fiber-unloads
  (with-root (root)
    (let ((released nil))
      (let ((fiber (context-plugin
                    root
                    (lambda (ctx config)
                      (declare (ignore config))
                      (context-effect ctx (lambda () (lambda () (setf released t))))))))
        (is (null released))
        (fiber-dispose fiber)
        (is (eq t released))))))

(test nested-effect-is-owned-by-its-registering-effect
  (with-root (root)
    (let ((inner-released nil))
      (let ((outer (context-effect
                    root
                    (lambda ()
                      (context-effect root
                                      (lambda ()
                                        (lambda () (setf inner-released t)))
                                      "inner"))
                    "outer")))
        (is (null inner-released))
        ;; disposing the outer effect also disposes the nested one, because the
        ;; nested wrapper was collected by the outer effect
        (funcall outer)
        (is (eq t inner-released))
        ;; neither label is listed among the root's live effects any more
        (let ((labels (mapcar #'effect-meta-label
                              (fiber-get-effects (context-fiber root)))))
          (is (not (member "outer" labels :test #'equal)))
          (is (not (member "inner" labels :test #'equal))))))))

(test effect-body-that-unloads-its-own-fiber-still-releases
  ;; Exercises the reentrant path: the effect body disposes its own fiber
  ;; before returning its disposer, so the fiber is already unloading when the
  ;; disposer is collected.
  (with-root (root)
    (let ((released nil)
          (fiber nil))
      (setf fiber
            (context-plugin
             root
             (lambda (ctx config)
               (declare (ignore config))
               (context-effect
                ctx
                (lambda ()
                  (let ((disposer (lambda () (setf released t))))
                    (fiber-dispose (context-fiber ctx))
                    disposer))))))
      (is (null (fiber-uid fiber)))
      (is (eq t released)))))

(test effect-label-appears-in-diagnostics
  (with-root (root)
    (context-effect root (lambda () nil) "labelled")
    (is (member "labelled"
                (mapcar #'effect-meta-label
                        (fiber-get-effects (context-fiber root)))
                :test #'equal))))
