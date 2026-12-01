;;;; index.lisp --- mount the native LLM seam inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a test constructed as a plugin.  The
;;;; native seam is a plain service the adapter mounts, provided under the same
;;;; consumer-visible key, so a test's `context-get' and the seam's entry points
;;;; meet the same object production code would.

(in-package #:eikonal.harness.test-support.llm-testkit)

(defun mount-native-llm
    (ctx &key attachments filesystem
              (key 'eikonal.harness.native.llm:llm))
  "Mount a native LLM runtime over CTX and answer (VALUES SERVICE FIBER).

ATTACHMENTS and FILESYSTEM are the service's two structural capabilities; each
is optional, as the source's `ctx.get' checks were.  KEY is the consumer-visible
key the runtime is provided under, the imported LLM symbol by default, which is
what the legacy plugin and every consumer import name.

The native runtime's own service name is what its constructor context knows it
by; the adapter's `:provide' entry maps that name onto KEY.  A fixture that used
to mount the legacy plugin calls this instead."
  (let* ((service (eikonal.harness.native.llm:make-llm-runtime
                   :context ctx
                   :attachments attachments
                   :filesystem filesystem))
         (name (eikonal.harness.native.service:service-name service)))
    (unless name
      (error "mount-native-llm: ~a has no service name" service))
    (values
     service
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list service)
            :provide (list (cons name key)))))))
