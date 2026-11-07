;;;; config.lisp --- a real validator plugged into the config slot
;;;;
;;;; Cordis takes any function that answers (VALUES CONFIG ISSUES), which is the
;;;; shape Schemastery's Standard Schema seam produces.  This exercises that seam
;;;; end to end, so the two systems are known to fit rather than assumed to.

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defparameter +service-config+
  (schemastery:schema-object
   (list :port (schemastery:schema-default (schemastery:schema-natural) 8080)
         :host (schemastery:schema-default (schemastery:schema-string) "localhost")))
  "A schema for a service's configuration, of the shape a plugin would declare.")

(defplugin config-consumer
    (:config (lambda (config) (schemastery:schema-validate +service-config+ config)))
    (ctx config)
  (declare (ignore ctx))
  config)

(test the-config-slot-takes-a-schemastery-validator
  (with-root (root)
    ;; only the port is named and the host arrives from the schema's default,
    ;; so the plugin sees the normalized configuration rather than the raw one
    (let ((fiber (context-plugin root 'config-consumer (list :port 9000))))
      (is (eq :active (fiber-state fiber)))
      (is (equal '(:port 9000 :host "localhost") (fiber-config fiber))))))

(test a-rejected-config-fails-the-fiber
  (with-root (root)
    (let ((fiber (context-plugin root 'config-consumer (list :port "x"))))
      (is (eq :failed (fiber-state fiber)))
      ;; the issue Schemastery produced survives into Cordis's own condition,
      ;; message and path together
      (is (search "$.port expected number but got x"
                  (princ-to-string (fiber-error fiber)))))))

(test an-omitted-config-still-resolves-through-the-schema
  (with-root (root)
    ;; a config that is not passed at all reaches the validator as NIL and comes
    ;; back as the schema's defaults
    (let ((fiber (context-plugin root 'config-consumer)))
      (is (eq :active (fiber-state fiber)))
      (is (equal '(:port 8080 :host "localhost") (fiber-config fiber))))))
