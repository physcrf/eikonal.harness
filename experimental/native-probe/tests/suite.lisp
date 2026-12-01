;;;; suite.lisp --- the D2 probe's suite

(in-package #:eikonal.harness.experimental.native-probe/tests)

(def-suite native-probe-suite
  :description "The native todo_write probe: schema, predicate, decode, and execute.")

(in-suite native-probe-suite)

(defun item (content status)
  (list "content" content "status" status))

(defun valid-wire (&optional (items (vector (item "write the probe" "pending"))))
  (list "todos" items))

(defun decoded (&optional (items (vector (item "write the probe" "pending"))))
  (native-todo-write-decode (valid-wire items)))

(test the-schema-is-the-json-schema-the-model-boundary-carries
  (is (equalp '("type" "object"
               "properties"
               ("todos"
                ("type" "array"
                 "items"
                 ("type" "object"
                  "properties"
                  ("content" ("type" "string" "description" "What the task is.")
                   "status"
                   ("type" "string"
                    "enum" #("pending" "in_progress" "completed")
                    "description" "pending | in_progress | completed"))
                  "required" #("content" "status")))))
             (native-todo-write-schema))))

(test the-compiled-predicate-accepts-the-contract-and-refuses-each-violation
  (is (native-todo-write-validate (valid-wire)))
  (is (native-todo-write-validate (valid-wire #())))
  (is (not (native-todo-write-validate (list "todos" (vector (item "x" "bogus"))))))
  (is (not (native-todo-write-validate (list "todos" (vector (list "content" "x"))))))
  (is (not (native-todo-write-validate (list "todos" (list (item "x" "pending"))))))
  (is (not (native-todo-write-validate (list)))))

(test decode-turns-the-wire-value-into-an-arguments-object
  (let ((args (decoded)))
    (is (typep args 'native-todo-write-arguments))
    (is (equalp (vector (item "write the probe" "pending"))
                (native-todo-write-arguments-todos args))))
  (signals native-tool-arguments-error
    (native-todo-write-decode (list "todos" (vector (item "x" "bogus"))))))

(test execute-returns-the-counts-and-appends-one-snapshot
  (let ((appended '()))
    (let* ((context (make-native-tool-context
                     :append (lambda (type payload) (push (cons type payload) appended))))
           (tool (make-instance 'native-todo-write))
           (value (execute-native-tool
                   tool context
                   (decoded (vector (item "one" "pending")
                                    (item "two" "in_progress")
                                    (item "three" "completed"))))))
      (is (equal 1 (length appended)))
      (is (eq :todo/write (caar appended)))
      (let ((counts (json-object-field value "counts")))
        (is (equal 1 (json-object-field counts "pending")))
        (is (equal 1 (json-object-field counts "inProgress")))
        (is (equal 1 (json-object-field counts "completed")))))))

(test execute-without-an-append-seam-still-answers
  (let* ((context (make-native-tool-context))
         (tool (make-instance 'native-todo-write))
         (value (execute-native-tool tool context (decoded))))
    (is (equal 1 (json-object-field (json-object-field value "counts") "pending")))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests native-probe-suite "Harness D2 native tool probe")
