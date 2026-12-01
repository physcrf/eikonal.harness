;;;; index.lisp --- mount the native job-registry seam inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a test subclassed and constructed against
;;;; a context.  The native seam is a plain service the adapter mounts, provided
;;;; under the same consumer-visible key, so a test's `context-get' and protocol
;;;; calls meet the same object the tree gives production code.

(in-package #:eikonal.harness.test-support.jobs-testkit)

(defun mount-native-jobs
    (ctx registry &optional (key eikonal.harness.native.jobs:+jobs-service-name+))
  "Mount the native job registry REGISTRY over CTX and answer (VALUES REGISTRY FIBER).

REGISTRY is a native registry instance — the abstract seam's subclass that
implements the members a case drives.  The adapter's `:provide' entry maps the
instance's own service name (its class keyword, `:JOB-REGISTRY' by default) onto
KEY, the consumer-visible +JOBS-SERVICE-NAME+ by default, which is the key a
consumer resolves and the one the tree's row provides.  A test that used to
construct a Cordis registry against CTX calls this instead; its `context-get' and
protocol calls meet the same object production code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name registry)))
    (unless name
      (error "mount-native-jobs: ~a has no service name; construct it with :NAME"
             registry))
    (values
     registry
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list registry)
            :provide (list (cons name key)))))))
