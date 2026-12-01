;;;; suite.lisp --- the native hub's checks
;;;;
;;;; The hub is mounted through the adapter under the consumer-visible `storage'
;;;; symbol, which is the whole point of the provide mapping: a consumer reaches
;;;; it exactly as it reached the ported service.

(in-package #:eikonal.harness.native.storage/tests)

(def-suite storage-hub-suite
  :description "The native storage hub: mounting forms under the consumer's symbol.")

(in-suite storage-hub-suite)

(defun mount-hub (ctx)
  "Mount the native hub and answer the context's `storage' object."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list (make-storage-hub))
         :provide (list (cons :storage-hub +storage-service-name+))))
  (cordis:context-get ctx +storage-service-name+))

(defun signalled-with-code (code thunk)
  (handler-case (progn (funcall thunk) nil)
    (storage-error (condition) (eq code (storage-error-code condition)))
    (error () nil)))

(test the-hub-is-reached-under-the-consumers-symbol
  (let ((ctx (cordis:make-context)))
    (is (typep (mount-hub ctx) 'storage-hub))))

(test the-hub-mounts-its-registry-and-its-forms
  (let* ((ctx (cordis:make-context))
         (hub (mount-hub ctx))
         (facility (list :marker t))
         (dispose (storage-mount-form hub :domain facility)))
    (is (typep (storage-backend-registry hub) 'backend-registry))
    (is (eq facility (storage-form hub :domain)))
    (is (eq facility (storage-domain hub)))
    (is (signalled-with-code :duplicate-mount
                             (lambda () (storage-mount-form hub :domain facility))))
    (funcall dispose)
    (is (signalled-with-code :form-not-mounted
                             (lambda () (storage-form hub :domain))))
    (is (signalled-with-code :form-not-mounted
                             (lambda () (storage-domain hub))))))

(test a-stale-mount-disposer-leaves-the-successor
  (let* ((ctx (cordis:make-context))
         (hub (mount-hub ctx))
         (first-facility (list :first t))
         (second-facility (list :second t))
         (stale (storage-mount-form hub :domain first-facility)))
    (funcall stale)
    (storage-mount-form hub :domain second-facility)
    (funcall stale)
    (is (eq second-facility (storage-form hub :domain)))))

(test disposal-withdraws-the-service
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin
                 ctx 'eikonal.harness.native.compat:native-context-plugin
                 (list :services (list (make-storage-hub))
                       :provide (list (cons :storage-hub +storage-service-name+))))))
    (is (typep (cordis:context-get ctx +storage-service-name+) 'storage-hub))
    (cordis:fiber-dispose fiber)
    (is (null (cordis:context-get ctx +storage-service-name+)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests storage-hub-suite "Native storage hub")
