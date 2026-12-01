;;;; suite.lisp --- the native todo slice's checks
;;;;
;;;; The composition here is the point: a real cordis tool registry (the
;;;; container the tree still uses) is injected into a native service, which
;;;; registers, executes, and withdraws its tool through that registry.  Nothing
;;;; in the production system knows it is talking to cordis.

(in-package #:eikonal.harness.native.tool-todo/tests)

(def-suite todo-suite
  :description "Native todo_write: config, registration, execution, withdrawal.")

(in-suite todo-suite)

(defun a-registry ()
  "A real tool registry, and the context that owns it, as the tree mounts them."
  (let ((ctx (cordis:make-context)))
    (cordis:context-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
    (cordis:context-plugin ctx 'eikonal.harness.core.tools:tool-runtime '())
    (values (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+)
            ctx)))

(defun a-service (&key (max-items 100))
  (multiple-value-bind (registry ctx) (a-registry)
    (values (make-todo-tool :registry registry
                            :context ctx
                            :configuration (make-todo-config (list :max-items max-items)))
            registry)))

(defun execute (registry todos)
  (eikonal.harness.core.tools:tool-runtime-execute
   registry
   (list :call-id "c1"
         :name +todo-write-tool-name+
         :arguments (list "todos" todos)
         :signal (make-abort-signal))
   :result-form :plist))

(defun a-todo (content status)
  (list "content" content "status" status))

(defun tool-names (registry)
  "The names TOOL-RUNTIME-SCHEMAS publishes; its models carry keyword keys."
  (loop for schema across (eikonal.harness.core.tools:tool-runtime-schemas registry)
        collect (getf schema :name)))

(test the-config-object-carries-the-policy
  (let ((configuration (make-todo-config '(:max-items 7))))
    (is (= 7 (todo-config-max-items configuration)))))

(test activation-registers-the-tool
  (multiple-value-bind (service registry) (a-service)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (is (member +todo-write-tool-name+ (tool-names registry) :test #'equal))
      (context-stop context)
      (is (not (member +todo-write-tool-name+ (tool-names registry) :test #'equal))))))

(test a-call-refuses-more-than-the-configured-maximum
  (multiple-value-bind (service registry) (a-service :max-items 2)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((result (execute registry
                             (vector (a-todo "one" "pending")
                                     (a-todo "two" "pending")
                                     (a-todo "three" "pending")))))
        (is (eq t (getf result :is-error)))
        (is (zerop (length (todo-tool-todos service)))))
      (context-stop context))))

(test a-call-replaces-the-list-and-counts-it
  (multiple-value-bind (service registry) (a-service)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let* ((todos (vector (a-todo "write" "pending")
                            (a-todo "test" "in_progress")
                            (a-todo "ship" "completed")))
             (result (execute registry todos))
             (value (getf result :value))
             (counts (nth-value 0 (json-object-field value "counts"))))
        (is (not (getf result :is-error)))
        (is (= 3 (length (todo-tool-todos service))))
        (is (= 1 (nth-value 0 (json-object-field counts "pending"))))
        (is (= 1 (nth-value 0 (json-object-field counts "inProgress"))))
        (is (= 1 (nth-value 0 (json-object-field counts "completed")))))
      (context-stop context))))

(test the-argument-schema-refuses-an-unknown-status
  (multiple-value-bind (service registry) (a-service)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((result (execute registry (vector (a-todo "write" "bogus")))))
        (is (eq t (getf result :is-error))))
      (context-stop context))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests todo-suite "Native todo_write tool")
