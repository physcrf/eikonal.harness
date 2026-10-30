;;;; suite.lisp --- the wire schema, the shared refusal surface, and test helpers

(in-package #:eikonal.harness.schedule.tool-schedule/tests)

(def-suite tool-schedule-suite :description "The host-task Schedule tools.")

(in-suite tool-schedule-suite)

(defun jget (object name)
  "OBJECT's member NAME, for the wire's string keys."
  (eikonal.harness.util.json:json-object-field object name))

(defun execute-tool (definition arguments &key agent)
  "DEFINITION's EXECUTE for ARGUMENTS."
  (funcall (jget definition "execute")
           arguments
           (list :agent agent :signal nil)))

;;; ---------------------------------------------------------------------------
;;; The wire schema
;;;

(test a-property-name-becomes-its-wire-spelling
  (is (equal "every_seconds" (wire-property-name :every-seconds)))
  (is (equal "time_zone" (wire-property-name :time-zone)))
  (is (equal "prompt" (wire-property-name :prompt))))

(test a-schema-object-translates-its-members
  (let ((wire (wire-schema (list :type "object"
                                 :additional-properties nil
                                 :properties (list :time (list :type "string" :required t))))))
    (is (equal "object" (jget wire "type")))
    (is (null (jget wire "additionalProperties")))
    (let ((properties (jget wire "properties")))
      (is (equal "string" (jget (jget properties "time") "type")))
      (is (jget (jget properties "time") "required"))))
  ;; A oneOf array of schemas keeps its order.
  (let ((wire (wire-schema (list :one-of (vector (list :type "string")
                                                 (list :type "object"))))))
    (is (vectorp (jget wire "oneOf")))
    (is (equal "object" (jget (aref (jget wire "oneOf") 1) "type")))))

(test required-parameters-collect-into-the-required-array
  (let ((wire (wire-parameters (list :prompt (list :type "string" :required t)
                                     :title (list :type "string" :required t)
                                     :after-seconds (list :type "number")))))
    (is (equal "string" (jget (jget wire "prompt") "type")))
    (is (equal "number" (jget (jget wire "after_seconds") "type")))
    (is (equal '("prompt" "title") (coerce (jget wire "required") 'list)))
    ;; A parameter map with no required member carries no required array.
    (let ((optional (wire-parameters (list :title (list :type "string")))))
      (is (null (jget optional "required"))))))

(test an-enum-keeps-its-values
  (let ((wire (wire-schema (list :type "string" :enum (vector "active" "paused")))))
    (is (equal '("active" "paused") (coerce (jget wire "enum") 'list)))))

;;; ---------------------------------------------------------------------------
;;; The shared guidance
;;;

(test the-authorization-instruction-is-the-upstream-text
  (is (string= (concatenate 'string
                            "Only create or modify scheduled tasks at the user's explicit request; "
                            "prior explicit user authorization for the running scheduled task remains valid.")
               +management-authorization+)))

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-schedule-suite "Harness schedule tool Common Lisp port")
