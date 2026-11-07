;;;; service.lisp --- the hub on a context, and the profile of its facilities

(in-package #:eikonal.harness.storage.storage/tests)

(in-suite storage-suite)

(test a-named-backends-service-key-is-derived
  ;; The key a backend plugin provides, so a data form injecting it cannot
  ;; activate before that backend registers.  The name is the deployment's, so the
  ;; key is a string built from it.
  (is (string= "storage.backend.json" (storage-backend-service-key "json")))
  (is (string= "storage.backend.tenant-a" (storage-backend-service-key "tenant-a"))))

(test the-hub-mounts-its-registry-and-its-forms
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'storage)))
    (is (eq :active (cordis:fiber-state fiber)))
    (let* ((hub (cordis:context-get ctx 'storage))
           (facility (list :marker t))
           (dispose (storage-mount-form hub :domain facility)))
      (is (typep hub 'storage))
      (is (typep (storage-backend-registry hub) 'backend-registry))
      (is (eq facility (storage-form hub :domain)))
      (is (eq facility (storage-domain hub)))
      (is (signalled-with-code :duplicate-mount
                               (lambda () (storage-mount-form hub :domain facility))))
      (funcall dispose)
      (is (signalled-with-code :form-not-mounted
                               (lambda () (storage-form hub :domain))))
      (is (signalled-with-code :form-not-mounted
                               (lambda () (storage-domain hub)))))))

(test a-stale-mount-disposer-leaves-the-successor
  ;; The mounting disposer is guarded the same way the registration one is.
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'storage))
         (hub (cordis:context-get ctx 'storage))
         (first-facility (list :first t))
         (second-facility (list :second t))
         (stale (storage-mount-form hub :domain first-facility)))
    (declare (ignore fiber))
    (funcall stale)
    (storage-mount-form hub :domain second-facility)
    (funcall stale)
    (is (eq second-facility (storage-form hub :domain)))))

(test disposal-does-not-close-a-backend
  ;; A registration is an effect and closing is not: the plugin that owns a
  ;; backend unregisters it first and closes it after.  The original states this
  ;; in prose, and the count is what makes it observable here.
  (let* ((registry (make-backend-registry))
         (backend (make-instance 'stub-backend))
         (dispose (backend-registry-register registry "json" backend)))
    (funcall dispose)
    (is (zerop (stub-backend-closes backend)))))

(test the-hub-does-not-serve-a-facet-it-was-not-given
  ;; A backend with no KV facet omits it rather than answering with something a
  ;; consumer would then act on, and the base class is what the omission reads as.
  (is (null (backend-kv (make-instance 'stub-backend)))))

(test disposal-releases-the-service
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'storage)))
    (is (typep (cordis:context-get ctx 'storage) 'storage))
    (cordis:fiber-dispose fiber)
    (is (null (cordis:context-get ctx 'storage)))))
