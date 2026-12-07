;;;; service.lisp --- the hub on a context, and the profile of its facilities

(in-package #:eikonal.harness.native.storage-protocol/tests)

(in-suite storage-suite)

(test a-named-backends-service-key-is-derived
  ;; The key a backend plugin provides, so a data form injecting it cannot
  ;; activate before that backend registers.  The name is the deployment's, so the
  ;; key is a string built from it.
  (is (string= "storage.backend.json" (storage-backend-service-key "json")))
  (is (string= "storage.backend.tenant-a" (storage-backend-service-key "tenant-a"))))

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
