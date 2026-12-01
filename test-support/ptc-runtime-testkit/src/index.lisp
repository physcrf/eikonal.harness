;;;; index.lisp --- mount the native PTC execution seam inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a test subclassed and constructed against
;;;; a context.  The native seam is a plain service the adapter mounts, provided
;;;; under the same consumer-visible key, so a test's `context-get' and protocol
;;;; calls meet the same object the tree gives production code.

(in-package #:eikonal.harness.test-support.ptc-runtime-testkit)

(defun mount-native-ptc-runtime
    (ctx runtime
     &optional (key eikonal.harness.native.ptc-runtime:+ptc-runtime-service-name+))
  "Mount the native PTC runtime RUNTIME over CTX and answer (VALUES RUNTIME FIBER).

RUNTIME is a native runtime instance — a subclass of
EIKONAL.HARNESS.NATIVE.PTC-RUNTIME:PTC-RUNTIME that implements the seam.  The
adapter's `:provide' entry maps the instance's own service name (the seam keyword
`:PTC-RUNTIME' by default, inherited by every backend) onto KEY, the
consumer-visible +PTC-RUNTIME-SERVICE-NAME+ by default, which is the key a
consumer resolves and the one the tree's row provides.  A test that used to mount
a Cordis runtime by name calls this instead; its `context-get' and protocol calls
meet the same object production code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name runtime)))
    (unless name
      (error "mount-native-ptc-runtime: ~a has no service name; construct it with :NAME"
             runtime))
    (values
     runtime
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list runtime)
            :provide (list (cons name key)))))))
