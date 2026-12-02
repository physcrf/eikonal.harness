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
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (values (cordis:context-get ctx eikonal.harness.native.tools:+tool-runtime-service-name+)
            ctx)))

(defvar *recorded* '())

(defun a-service (&key (max-items 100) (parallel nil) (recorder (lambda (exec todos)
                                                    (declare (ignore exec))
                                                    todos)))
  (multiple-value-bind (registry ctx) (a-registry)
    (values (make-todo-tool :registry registry
                            :context ctx
                            :configuration (make-todo-config
                                            (list :max-items max-items
                                                  :allow-parallel-in-progress parallel))
                            :recorder recorder)
            registry)))

(defun execute (registry todos)
  (eikonal.harness.native.tools:tool-runtime-execute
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
  (loop for schema across (eikonal.harness.native.tools:tool-runtime-schemas registry)
        collect (getf schema :name)))

(test the-recorder-sees-the-whole-list
  (let ((*recorded* '()))
    (multiple-value-bind (service registry)
        (a-service :recorder (lambda (exec todos)
                               (declare (ignore exec))
                               (push todos *recorded*)))
      (let ((context (make-service-context :services (list service))))
        (context-start context)
        (execute registry (vector (a-todo "one" "pending")))
        (is (= 1 (length *recorded*)))
        (is (= 1 (length (first *recorded*))))
        (context-stop context)))))

(test an-agentless-call-is-refused-by-the-default-recorder
  (multiple-value-bind (service registry) (a-service :recorder nil)
    ;; RECORDER NIL means the slot's own default, the session recorder.
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((result (execute registry (vector (a-todo "one" "pending")))))
        (is (eq t (getf result :is-error))))
      (context-stop context))))

(test the-fold-is-last-write-wins
  (let* ((first (eikonal.harness.native.session:decode-event
                 (list :type :todo/write :seq 1 :time 1
                       :data (list :todos (vector (a-todo "a" "pending"))))))
         (second (eikonal.harness.native.session:decode-event
                  (list :type :todo/write :seq 2 :time 2
                        :data (list :todos (vector (a-todo "b" "completed"))))))
         (state (todos-fold (todos-fold nil first) second)))
    (is (= 1 (length state)))
    (is (equal "b" (nth-value 0 (json-object-field (aref state 0) "content"))))))

(test the-fold-clears-on-turn-start-and-ignores-others
  (let* ((write (eikonal.harness.native.session:decode-event
                 (list :type :todo/write :seq 1 :time 1
                       :data (list :todos (vector (a-todo "a" "pending"))))))
         (turn (eikonal.harness.native.session:decode-event
                (list :type :turn/start :seq 2 :time 2 :data (list :turn 1))))
         (other (eikonal.harness.native.session:decode-event
                 (list :type :turn/end :seq 3 :time 3
                       :data (list :turn 1 :reason :completed))))
         (state (todos-fold nil write)))
    (is (null (todos-fold state turn)))
    (is (eq state (todos-fold state other)))))

(test the-state-schema-refuses-a-non-list
  (signals error (todos-state-schema "not a list"))
  (is (null (todos-state-schema nil)))
  (is (vectorp (todos-state-schema #()))))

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

(test duplicate-content-is-refused
  (multiple-value-bind (service registry) (a-service)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((result (execute registry (vector (a-todo "same" "pending")
                                              (a-todo "same" "completed")))))
        (is (eq t (getf result :is-error))))
      (context-stop context))))

(test parallel-in-progress-follows-the-configuration
  (multiple-value-bind (service registry) (a-service)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (is (eq t (getf (execute registry (vector (a-todo "a" "in_progress")
                                                (a-todo "b" "in_progress")))
                      :is-error)))
      (context-stop context)))
  (multiple-value-bind (service registry) (a-service :parallel t)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (is (not (getf (execute registry (vector (a-todo "a" "in_progress")
                                               (a-todo "b" "in_progress")))
                     :is-error)))
      (context-stop context))))

(test the-description-states-the-policy
  (multiple-value-bind (service registry) (a-service)
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((description (loop for schema across
                               (eikonal.harness.native.tools:tool-runtime-schemas registry)
                               when (equal "todo_write" (getf schema :name))
                                 return (getf schema :description))))
        (is (search "AT MOST ONE" description)))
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
