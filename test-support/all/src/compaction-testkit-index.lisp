;;;; index.lisp --- mount the native compaction seam inside a test tree
;;;;
;;;; The seam is a plain native service mounted through the host and provided
;;;; under the consumer-visible key, so a test's `host-service' read and protocol
;;;; calls meet the same object the tree gives production code.

(in-package #:eikonal.harness.test-support.compaction-testkit)

(defun mount-native-compaction
    (ctx engine
     &optional (key eikonal.harness.native.compaction:+compaction-service-name+))
  "Mount the native compaction engine ENGINE over CTX and answer (VALUES ENGINE FIBER).

ENGINE is a native service instance — normally a subclass of
EIKONAL.HARNESS.NATIVE.COMPACTION:COMPACTION-ENGINE — whose own service name is
what the native context knows it by.  The adapter's `:provide' entry maps that
name onto KEY, the symbol +COMPACTION-SERVICE-NAME+ by default, which is the key a
consumer resolves and the one the native providers register under.  A fixture
calls this instead; its `host-service' read and protocol calls meet the same
object production code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name engine)))
    (unless name
      (error "mount-native-compaction: ~a has no service name; construct it with :NAME"
             engine))
    (values
     engine
     (host:context-mount-bundle ctx (list engine) :provide (list (cons name key))))))
