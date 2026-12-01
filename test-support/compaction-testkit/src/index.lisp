;;;; index.lisp --- mount the native compaction seam inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a test subclassed and constructed
;;;; against a context.  The native seam is a plain service the adapter mounts,
;;;; provided under the same consumer-visible key, so a test's `context-get' and
;;;; protocol calls meet the same object the tree gives production code.

(in-package #:eikonal.harness.test-support.compaction-testkit)

(defun mount-native-compaction
    (ctx engine
     &optional (key eikonal.harness.native.compaction:+compaction-service-name+))
  "Mount the native compaction engine ENGINE over CTX and answer (VALUES ENGINE FIBER).

ENGINE is a native service instance — normally a subclass of
EIKONAL.HARNESS.NATIVE.COMPACTION:COMPACTION-ENGINE — whose own service name is
what the native context knows it by.  The adapter's `:provide' entry maps that
name onto KEY, the symbol +COMPACTION-SERVICE-NAME+ by default, which is the key a
consumer resolves and the one the legacy providers register under.  A fixture
that used to mount a Cordis service directly calls this instead; its
`context-get' and protocol calls meet the same object production code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name engine)))
    (unless name
      (error "mount-native-compaction: ~a has no service name; construct it with :NAME"
             engine))
    (values
     engine
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list engine)
            :provide (list (cons name key)))))))
