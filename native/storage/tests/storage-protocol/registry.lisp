;;;; registry.lisp --- the named-backend table and the unit-name vocabulary

(in-package #:eikonal.harness.native.storage-protocol/tests)

(in-suite storage-suite)

(test a-registered-backend-resolves-and-disposes
  ;; Register, resolve, list, dispose, and resolve again: the original's first
  ;; registry case, including the refusal that follows disposal.
  (let* ((registry (make-backend-registry))
         (backend (make-instance 'stub-backend))
         (dispose (backend-registry-register registry "json" backend)))
    (is (eq backend (backend-registry-get registry "json")))
    (is (equal '("json") (backend-registry-names registry)))
    (funcall dispose)
    (is (null (backend-registry-names registry)))
    (is (signalled-with-code :backend-not-found
                             (lambda () (backend-registry-get registry "json"))))))

(test a-duplicate-name-is-refused
  (let ((registry (make-backend-registry)))
    (backend-registry-register registry "json" (make-instance 'stub-backend))
    (is (signalled-with-code
         :duplicate-backend
         (lambda () (backend-registry-register registry "json"
                                                (make-instance 'stub-backend)))))))

(test a-stale-registration-disposer-leaves-the-successor
  ;; A disposer removes only its own registration's contribution: after a dispose
  ;; and a re-registration under the same name, firing the stale one again must
  ;; leave the successor in place.
  (let* ((registry (make-backend-registry))
         (first-backend (make-instance 'stub-backend))
         (second-backend (make-instance 'stub-backend))
         (stale (backend-registry-register registry "json" first-backend)))
    (funcall stale)
    (backend-registry-register registry "json" second-backend)
    (funcall stale)
    (is (eq second-backend (backend-registry-get registry "json")))))

(test a-missing-backend-names-what-is-registered
  ;; The refusal carries the name that was asked for and the names that are, which
  ;; is the list the original interpolates into its message.
  (let ((registry (make-backend-registry)))
    (backend-registry-register registry "json" (make-instance 'stub-backend))
    (let ((condition (signalled-condition
                      (lambda () (backend-registry-get registry "sqlite")))))
      (is (typep condition 'backend-not-found-error))
      (is (string= "sqlite" (backend-not-found-error-name condition)))
      (is (equal '("json") (backend-not-found-error-registered condition))))))

(test unit-and-table-names
  ;; `UNIT_NAME_RE' accepts one lower-case letter, then lower-case letters, digits,
  ;; and underscores.  Both endpoints are pinned because the name is what a backend
  ;; materializes as a file-name or SQL-identifier segment.
  (is (unit-name-p "a"))
  (is (unit-name-p "cache_2"))
  (is (unit-name-p "a1_b"))
  (is (not (unit-name-p "")))
  (is (not (unit-name-p "Cache")))
  (is (not (unit-name-p "1cache")))
  (is (not (unit-name-p "_cache")))
  (is (not (unit-name-p "cache-2")))
  (is (not (unit-name-p "cache.2")))
  (is (not (unit-name-p "cache unit")))
  ;; A symbol is not a name a medium can be given, so the predicate refuses one
  ;; rather than reading its spelling.
  (is (not (unit-name-p :cache))))
