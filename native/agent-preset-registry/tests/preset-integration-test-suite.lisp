;;;; suite.lisp --- the declarative row and the subagent composition seam
;;;;
;;;; The source suites mounted a bare registry and a Cordis plugin.  Here both
;;;; sides go through the native container: the registry is constructed with its
;;;; constructor arguments and mounted with NATIVE-CONTEXT-PLUGIN, the service
;;;; resolves the instance with HOST-SERVICE, and the row's service is mounted
;;;; the same way with `:provide nil'.  The two suites' checks are kept
;;;; one-for-one: seven for the composition seam, four for the row's schema, and
;;;; five for registration and unload.

(in-package #:eikonal.harness.native.agent-preset-integration/tests)

(def-suite agent-preset-integration-suite
  :description "The registry answers the composition seam and the row registers its definition.")

(in-suite agent-preset-integration-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(eikonal.harness.native.service:define-service
    native-agent-preset-integration-probe () ())

(host:define-hosted-service native-agent-preset-integration-probe (host config))

(defun row-config
    (&key (id "standard")
          (plugins (vector (list :name "native-agent-preset-integration-probe"))))
  "The row's configuration: identity, display fields, and its child plugins."
  (list :id id :name "Standard" :description "The standard preset."
        :order 1 :plugins plugins))

(defun mount-registry (ctx)
  "Mount the native registry service over CTX, answering its fiber.

The adapter provides the service under +AGENT-PRESETS-SERVICE-NAME+, the key
consumers import, so HOST-SERVICE resolves the same object production sees."
  (let ((service (make-agent-presets-service
                  :context ctx
                  :configuration (list :default "standard"))))
    (values service
            (host:context-mount-bundle ctx (list service) :provide (list (cons :agent-presets-service
                                        +agent-presets-service-name+))))))

(defun registry-of (ctx)
  "The registry instance CTX provides, resolved by the consumer's key."
  (host-service ctx +agent-presets-service-name+))

(defun mount-integration (ctx configuration)
  "Mount the row's native service over CTX, answering (VALUES SERVICE FIBER).

The registry instance is resolved from CTX with HOST-SERVICE and handed to the
service as a constructor argument; the row provides nothing back to the tree."
  (let ((service (make-agent-preset-integration-service
                  :context ctx
                  :registry (registry-of ctx)
                  :configuration configuration)))
    (values service
            (host:context-mount-bundle ctx (list service) :provide nil))))

(defun registry-with-preset (ctx)
  "The mounted registry with one `standard' definition registered under CTX."
  (let ((registry (registry-of ctx)))
    (agent-preset-registry-register registry (row-config) :context ctx)
    registry))

;;; ---------------------------------------------------------------------------
;;; The composition seam
;;; ---------------------------------------------------------------------------

(test a-parent-with-no-preset-composes-nothing
  (let ((owner (host:make-context)))
    (mount-registry owner)
    (let* ((registry (registry-with-preset owner))
           (parent-scope (create-scope owner (list :seam-free-parent)))
           (child-scope (create-scope owner (list :seam-free-child))))
      (let ((parent-ctx (scope-ctx parent-scope))
            (child-ctx (scope-ctx child-scope)))
        (is (null (agent-presets-composed-preset registry parent-ctx)))
        (is (null (agent-presets-compose-from registry child-ctx parent-ctx)))
        (scope-dispose parent-scope)
        (scope-dispose child-scope)))))

(test the-seam-composes-a-child-from-its-parent
  (let ((owner (host:make-context)))
    (mount-registry owner)
    (let* ((registry (registry-with-preset owner))
           (parent-scope (create-scope owner (list :seam-child-parent)))
           (child-scope (create-scope owner (list :seam-child))))
      (let ((parent-ctx (scope-ctx parent-scope))
            (child-ctx (scope-ctx child-scope)))
        ;; Bind the parent through the registry's mount path.
        (agent-presets-mount registry parent-ctx "standard")
        (is (string= "standard" (agent-presets-composed-preset registry parent-ctx)))
        (is (string= "standard" (agent-presets-compose-from registry child-ctx parent-ctx)))
        (is (string= "standard" (agent-presets-composed-preset registry child-ctx)))
        (scope-dispose parent-scope)
        (scope-dispose child-scope)))))

(test the-seam-mounts-an-explicit-preset-for-a-child
  (let ((owner (host:make-context)))
    (mount-registry owner)
    (let* ((registry (registry-with-preset owner))
           (child-scope (create-scope owner (list :seam-explicit))))
      (let ((child-ctx (scope-ctx child-scope)))
        (is (string= "standard" (agent-presets-mount registry child-ctx "standard")))
        (is (string= "standard" (agent-presets-composed-preset registry child-ctx)))
        (scope-dispose child-scope)))))

;;; ---------------------------------------------------------------------------
;;; The declarative row
;;; ---------------------------------------------------------------------------

(test the-row-schema-requires-an-identity-and-a-plugin-list
  (is (string= "standard" (getf (validate-config (row-config)) :id)))
  (signals agent-preset-configuration-error
    (validate-config (list :plugins (vector))))
  (signals agent-preset-configuration-error
    (validate-config (list :id "" :plugins (vector))))
  (signals agent-preset-configuration-error
    (validate-config (list :id "a"))))

(test loading-the-row-registers-its-definition
  (let ((owner (host:make-context)))
    (mount-registry owner)
    (let ((registry (registry-of owner)))
      (multiple-value-bind (service fiber)
          (mount-integration
           owner
           (row-config
            :plugins
            (vector (list :name "native-agent-preset-integration-missing-probe"))))
        (declare (ignore service))
        (is (not (null fiber)))
        (let ((rows (agent-preset-registry-rows registry)))
          (is (= 1 (length rows)))
          (is (string= "standard" (getf (first rows) :id)))
          ;; The row's own mount fails here (the probe is not registered in this
          ;; image), and the declaration reports it instead of disappearing.
          (is (stringp (getf (first rows) :broken))))
        ;; Unloading the declaring row unregisters its definition.
        (host:fiber-dispose fiber)
        (is (null (agent-preset-registry-rows registry)))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests agent-preset-integration-suite
  "Harness agent-preset integration Common Lisp port")


(defun eikonal.harness.native.agent-preset-registry/tests::run-tests ()
  "Run the registry and the merged integration suites."
  (let ((registry (run 'eikonal.harness.native.agent-preset-registry/tests::agent-preset-registry-suite))
        (integration (run 'agent-preset-integration-suite)))
    (explain! registry)
    (explain! integration)
    (unless (and (results-status registry) (results-status integration))
      (error "agent-preset tests failed."))))
