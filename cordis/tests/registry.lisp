;;;; registry.lisp --- plugin shapes, injection, and config validation

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defplugin registry-plain-plugin () (ctx config)
  (declare (ignore ctx config))
  nil)

(defplugin registry-injected-plugin (:inject '(registry-target)) (ctx config)
  (declare (ignore ctx config))
  nil)

(defplugin registry-validated-plugin
    (:config (lambda (config)
               (if (eq (car config) :ok)
                   (values config nil)
                   (values nil (list (list "expected :ok" '(config)))))))
    (ctx config)
  (declare (ignore ctx config))
  nil)

(defservice registry-class-plugin (service) ())

(defclass registry-object-plugin (object-plugin) ())

(defmethod plugin-apply ((plugin registry-object-plugin) ctx config)
  (declare (ignore plugin ctx config))
  nil)

(test registry-allocates-increasing-uids
  (with-root (root)
    (let ((registry (context-registry root)))
      (is (= 1 (registry-next-uid registry)))
      (is (= 2 (registry-next-uid registry))))))

(test registry-allocates-unique-uids-under-contention
  ;; The counter is shared by agents that activate their first plugin at the same
  ;; time; a lost increment hands two fibers the same uid.
  (with-root (root)
    (let* ((registry (context-registry root))
           (threads (loop repeat 8
                          collect (sb-thread:make-thread
                                   (lambda ()
                                     (loop repeat 100
                                           collect (registry-next-uid registry))))))
           (uids (mapcan #'sb-thread:join-thread threads)))
      (is (= 800 (length uids)))
      (is (= 800 (length (remove-duplicates uids)))))))

(test registry-tracks-plugin-runtimes
  (with-root (root)
    (let ((registry (context-registry root)))
      (context-plugin root 'registry-plain-plugin)
      (is (= 1 (registry-size registry)))
      (is (registry-has registry 'registry-plain-plugin))
      (is (not (null (registry-get registry 'registry-plain-plugin))))
      (is (= 1 (length (registry-keys registry))))
      (is (= 1 (length (registry-values registry))))
      (is (= 1 (length (registry-entries registry))))
      (let ((visits 0))
        (registry-foreach registry
                          (lambda (runtime callback)
                            (declare (ignore runtime callback))
                            (incf visits)))
        (is (= 1 visits)))
      (is (not (null (registry-delete registry 'registry-plain-plugin))))
      (is (zerop (registry-size registry)))
      (is (null (registry-has registry 'registry-plain-plugin))))))

(test registry-reuses-one-runtime-per-plugin
  (with-root (root)
    (let* ((registry (context-registry root))
           (first (context-plugin root 'registry-plain-plugin))
           (second (context-plugin root 'registry-plain-plugin)))
      (is (eq (fiber-runtime first) (fiber-runtime second)))
      (is (not (eq first second)))
      (is (= 1 (registry-size registry))))))

(test registry-delete-disposes-every-fiber
  (with-root (root)
    (let* ((registry (context-registry root))
           (first (context-plugin root 'registry-plain-plugin))
           (second (context-plugin root 'registry-plain-plugin)))
      (is (= 2 (length (dl-values
                        (plugin-runtime-fibers
                         (registry-get registry 'registry-plain-plugin))))))
      (registry-delete registry 'registry-plain-plugin)
      (is (null (fiber-uid first)))
      (is (null (fiber-uid second)))
      (is (eq :disposed (fiber-state first)))
      (is (eq :disposed (fiber-state second)))
      (is (zerop (registry-size registry))))))

(test every-supported-plugin-shape-starts
  (with-root (root)
    ;; a name registered by DEFPLUGIN
    (is (eq :active (fiber-state (context-plugin root 'registry-plain-plugin))))
    ;; a bare function
    (is (eq :active (fiber-state
                     (context-plugin root
                                     (lambda (ctx config)
                                       (declare (ignore ctx config))
                                       nil)))))
    ;; a CLOS class registered by DEFSERVICE
    (is (eq :active (fiber-state (context-plugin root 'registry-class-plugin))))
    ;; an OBJECT-PLUGIN instance
    (is (eq :active (fiber-state
                     (context-plugin root (make-instance 'registry-object-plugin)))))))

(test class-plugin-registers-its-service
  (with-root (root)
    (context-plugin root 'registry-class-plugin)
    (let ((instance (context-get root 'registry-class-plugin)))
      (is (typep instance 'registry-class-plugin))
      (is (eq 'registry-class-plugin (service-name instance))))))

(test unsupported-plugin-shapes-are-rejected
  (with-root (root)
    (signals invalid-plugin-error (context-plugin root 42))
    (signals invalid-plugin-error (context-plugin root "not a plugin"))
    (signals invalid-plugin-error (context-plugin root nil))))

(test plugin-metadata-is-registered-under-its-name
  (is (equal "registry-plain-plugin"
             (plugin-spec-name (lookup-plugin 'registry-plain-plugin))))
  (is (equal '(registry-target)
             (plugin-spec-inject (lookup-plugin 'registry-injected-plugin)))))

(test inject-array-form-requests-without-config
  (let ((resolved (inject-resolve '(alpha beta))))
    (is (hash-has-key-p resolved 'alpha))
    (is (null (gethash 'alpha resolved)))
    (is (equal '(alpha beta)
               (sort (alexandria:hash-table-keys resolved) #'string<
                     :key #'symbol-name)))))

(test inject-alist-form-carries-intercept-config
  (let ((resolved (inject-resolve '((alpha . (:level 3)) (beta . nil)))))
    (is (equal '(:level 3) (gethash 'alpha resolved)))
    ;; membership, not truthiness, decides whether a service is requested
    (is (hash-has-key-p resolved 'beta))
    (is (null (gethash 'beta resolved)))))

(test inject-nil-requests-nothing
  (is (zerop (hash-table-count (inject-resolve nil)))))

(test invalid-inject-declaration-is-rejected
  (let ((condition (catch-cordis-error (lambda () (inject-resolve 42)))))
    (is (typep condition 'invalid-inject-error))
    ;; the declaration is carried on the condition, not just in its report
    (is (= 42 (invalid-inject-error-inject condition)))
    (is (eq :invalid-inject (cordis-error-code condition)))))

(test config-validation-gates-startup
  (with-root (root)
    (let ((fiber (context-plugin root 'registry-validated-plugin '(:bad))))
      (is (eq :failed (fiber-state fiber)))
      (signals validation-error (fiber-await fiber)))
    (let ((fiber (context-plugin root 'registry-validated-plugin '(:ok 1))))
      (is (eq :active (fiber-state fiber)))
      (is (equal '(:ok 1) (fiber-config fiber))))))

(test injected-plugin-waits-for-its-service
  (with-root (root)
    (let ((fiber (context-plugin root 'registry-injected-plugin)))
      (is (eq :pending (fiber-state fiber)))
      (context-provide root 'registry-target 1)
      (is (eq :active (fiber-state fiber)))
      (is (not (null (registry-get (context-registry root)
                                   'registry-injected-plugin)))))))

(test context-inject-runs-the-callback-once-dependencies-exist
  (with-root (root)
    (let ((ran nil))
      (let ((fiber (context-inject
                    root '(registry-gate)
                    (lambda (ctx config)
                      (declare (ignore ctx config))
                      (setf ran t)))))
        (is (eq :pending (fiber-state fiber)))
        (is (null ran))
        (context-provide root 'registry-gate 1)
        (is (eq :active (fiber-state fiber)))
        (is (eq t ran))))))

(test resolver-classifies-every-supported-plugin-shape
  ;; CONTEXT-PLUGIN goes through this, but the shape questions are worth pinning
  ;; on their own: the dispatch order decides which of the four callable shapes
  ;; wins, and a missing clause silently becomes "unsupported plugin"
  (with-root (root)
    (let ((registry (context-registry root)))
      ;; an already-resolved spec passes through untouched
      (let ((spec (make-plugin-spec :name "given")))
        (is (eq spec (registry-resolve registry spec))))
      ;; a name registered by DEFPLUGIN keeps its declared metadata
      (is (equal "registry-plain-plugin"
                 (plugin-spec-name (registry-resolve registry 'registry-plain-plugin))))
      (is (equal '(registry-target)
                 (plugin-spec-inject
                  (registry-resolve registry 'registry-injected-plugin))))
      ;; a bare function becomes an anonymous plugin
      (let ((spec (registry-resolve registry (lambda (ctx config)
                                               (declare (ignore ctx config))
                                               nil))))
        (is (null (plugin-spec-name spec)))
        (is (functionp (plugin-spec-invoke spec))))
      ;; a CLOS class resolves to its declaration
      (is (equal "registry-class-plugin"
                 (plugin-spec-name (registry-resolve registry 'registry-class-plugin))))
      ;; an OBJECT-PLUGIN instance resolves to a spec that invokes it
      (let ((spec (registry-resolve registry (make-instance 'registry-object-plugin))))
        (is (null (plugin-spec-name spec)))
        (is (functionp (plugin-spec-invoke spec))))
      ;; everything else has no resolution, which CONTEXT-PLUGIN turns into
      ;; INVALID-PLUGIN-ERROR
      (is (null (registry-resolve registry 42)))
      (is (null (registry-resolve registry "text"))))))
