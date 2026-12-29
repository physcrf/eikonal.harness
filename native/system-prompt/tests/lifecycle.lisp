;;;; lifecycle.lisp --- the native service's built-in registration lifetime
;;;;
;;;; The source's built-ins were effects on the service's own fiber.  The native
;;;; service keeps their disposers and runs them in reverse, so stopping the
;;;; providing fiber withdraws them and leaves no residue.

(in-package #:eikonal.harness.native.system-prompt/tests)

(in-suite system-prompt-suite)

(test natively-mounts-and-releases-the-built-ins
  ;; Activation registers the built-ins; deactivation withdraws every one.
  (let* ((ctx (make-context))
         (service (eikonal.harness.native.system-prompt:make-system-prompt
                   :context ctx
                   :configuration
                   (make-system-prompt-config
                    (list :include-harness-identity nil)))))
    (eikonal.harness.native.service:activate service)
    (is (equal (list +persona-prefix-section+ +persona-suffix-section+)
               (section-names (system-prompt-assemble service ctx))))
    (eikonal.harness.native.service:deactivate service)
    (is (null (section-names (system-prompt-assemble service ctx))))))
