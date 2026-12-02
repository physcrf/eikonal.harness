;;;; index.lisp --- mount the native system-prompt registry inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a fixture loaded by plugin name.  The
;;;; native seam is a plain service the adapter mounts, provided under the same
;;;; consumer-visible key, so a fixture's `context-get' and protocol calls meet
;;;; the same object production code would.

(in-package #:eikonal.harness.test-support.system-prompt-testkit)

(defun mount-native-system-prompt
    (ctx &key configuration
              (emit (eikonal.harness.native.compat:emitter-capability ctx))
              (await t)
              (provide t))
  "Mount the native system-prompt registry over CTX and answer (VALUES SERVICE FIBER).

CONFIGURATION is the row's own configuration plist; the service resolves and
validates it while it is constructed, so an unusable value signals here rather
than at the first registration.  EMIT is the host emitter capability the
`system-prompt/change' notification is emitted through, by default CTX's own
emitter.  AWAIT re-signals a failed load, which is what the source's PLUG did;
PROVIDE NIL mounts the service without publishing it, for a case that drives the
instance directly.

The native registry's own service name is what its constructor context knows it
by (`:SYSTEM-PROMPT'); the adapter's `:provide' entry maps that name onto
+SYSTEM-PROMPT-SERVICE-NAME+, the key a consumer resolves and the one the tree's
row provides."
  (let* ((service (eikonal.harness.native.system-prompt:make-system-prompt
                   :context ctx
                   :configuration configuration
                   :emit emit))
         (name (eikonal.harness.native.service:service-name service))
         (fiber
           (cordis:context-plugin
            ctx
            'eikonal.harness.native.compat:native-context-plugin
            (list :services (list service)
                  :provide (when provide
                             (list (cons name
                                         eikonal.harness.native.system-prompt:+system-prompt-service-name+)))))))
    (when (and await (eq :failed (cordis:fiber-state fiber)))
      (cordis:fiber-await fiber))
    (values service fiber)))
