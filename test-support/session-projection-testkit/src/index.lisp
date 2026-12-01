;;;; index.lisp --- mount the native projection registry inside a test tree

(in-package #:eikonal.harness.test-support.session-projection-testkit)

(defun mount-native-session-projection (ctx)
  "Mount the native session-projection registry over CTX and answer its fiber.

The registry takes only the host listener capability; it is provided under the
consumer-visible name so a test's protocol calls meet the same object the tree
gives production code.  A test that previously mounted the ported plugin calls this
instead."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.session-projection:make-session-projection-registry
                :on (eikonal.harness.native.compat:listener-capability ctx)))
         :provide (list (cons :session-projection-registry
                              eikonal.harness.native.session-projection:+session-projections-service-name+)))))
