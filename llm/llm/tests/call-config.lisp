;;;; call-config.lisp --- call-header equality and request identity

(in-package #:dsh.llm.llm/tests)

(in-suite llm-suite)

(defparameter +base-config+ (list :provider "p" :model "m"))

(test compares-every-field-including-the-stop-list
  (is (call-config-equals +base-config+ +base-config+))
  (is (not (call-config-equals +base-config+ (list :provider "x" :model "m"))))
  (is (not (call-config-equals +base-config+ (list :provider "p" :model "x"))))
  (is (not (call-config-equals (list* :reasoning-effort "high" +base-config+) +base-config+)))
  (is (call-config-equals (list* :reasoning-effort "high" +base-config+)
                          (list* :reasoning-effort "high" +base-config+)))
  (is (not (call-config-equals (list* :temperature 0.5 +base-config+) +base-config+)))
  (is (not (call-config-equals (list* :max-tokens 1 +base-config+)
                               (list* :max-tokens 2 +base-config+))))
  (is (not (call-config-equals (list* :stop (vector "a") +base-config+) +base-config+)))
  (is (not (call-config-equals (list* :stop (vector "a") +base-config+)
                               (list* :stop (vector "a" "b") +base-config+))))
  (is (not (call-config-equals (list* :stop (vector "a") +base-config+)
                               (list* :stop (vector "b") +base-config+))))
  (is (call-config-equals (list* :stop (vector "a" "b") +base-config+)
                          (list* :stop (vector "a" "b") +base-config+))))

(test marks-only-the-exact-request-object
  ;; A copy with the same content is not one, which is the distinction the marker
  ;; exists to make: the loop's request is a pure function of the session log.
  (let* ((request (list :provider "mock" :model "model" :messages (vector)))
         (copy (copy-list request)))
    (is (not (is-agent-loop-request request)))
    (is (eq request (mark-agent-loop-request request)))
    (is (is-agent-loop-request request))
    (is (not (is-agent-loop-request copy)))
    (is (not (is-agent-loop-request (list :provider "mock" :model "model"
                                          :messages (vector)))))))
