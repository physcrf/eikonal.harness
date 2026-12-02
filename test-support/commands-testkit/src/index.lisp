;;;; index.lisp --- mount the native command registry inside a test tree

(in-package #:eikonal.harness.test-support.commands-testkit)

(defun mount-native-commands (ctx)
  "Mount the native command registry over CTX and answer its fiber.

The service is provided under the consumer-visible name, so protocol calls and
`host-service' read meet the same object the tree gives production code.  A test that
previously mounted the ported `command-runtime' plugin calls this instead."
  (host:context-mount-bundle ctx (list (eikonal.harness.native.commands:make-command-runtime-service
                :context ctx
                :attachments (lambda ()
                               (handler-case
                                   (host:host-service
                                    ctx eikonal.harness.native.attachment:+attachments-service-name+)
                                 (error () nil)))
                :warn (let ((logger (host:context-logger ctx)))
                        (lambda (control &rest arguments)
                          (apply #'host:logger-warn logger control arguments))))) :provide (list (cons :command-runtime-service
                              eikonal.harness.native.commands:+commands-service-name+))))
