;;;; index.lisp --- mount the native agent registry inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a fixture plugged by class name.  The
;;;; native seam is a plain service whose projection registry and status-listener
;;;; capability are constructor arguments.  This helper resolves the projection
;;;; registry from the tree the caller already mounted, constructs the registry,
;;;; and provides it through the compat adapter under the legacy consumer-visible
;;;; key, so a fixture's `context-get' and protocol calls meet the same object
;;;; production code would.

(in-package #:eikonal.harness.test-support.agent-testkit)

(defun mount-native-agent
    (ctx &key (projections nil projections-p)
           (on nil on-p)
           (await t)
           (provide t))
  "Mount the native agent registry over CTX and answer (VALUES SERVICE FIBER).

PROJECTIONS defaults to the session-projection registry CTX already provides; a
case that exercises a construction without one passes NIL explicitly.  ON is the
host listener capability the `internal/status' subscription is installed through,
by default CTX's own listener capability.

The service's own name (its class keyword, `:AGENT-REGISTRY') is what the
adapter's `:provide' entry maps onto +AGENTS-SERVICE-NAME+, the key a consumer
resolves and the one the tree's row provides.  AWAIT re-signals a failed load,
which is what PLUG did; PROVIDE NIL mounts the service without publishing it, for
a case that drives the instance directly."
  (let* ((projections
           (if projections-p
               projections
               (cordis:context-get
                ctx
                eikonal.harness.native.session-projection:+session-projections-service-name+
                :strict nil)))
         (on (if on-p on (eikonal.harness.native.compat:listener-capability ctx)))
         (service (eikonal.harness.native.agent:make-agent-registry
                   :context ctx
                   :projections projections
                   :on on))
         (name (eikonal.harness.native.service:service-name service))
         (fiber
           (cordis:context-plugin
            ctx
            'eikonal.harness.native.compat:native-context-plugin
            (list :services (list service)
                  :provide (when provide
                             (list (cons name
                                         eikonal.harness.native.agent:+agents-service-name+)))))))
    (when (and await (eq :failed (cordis:fiber-state fiber)))
      (cordis:fiber-await fiber))
    (values service fiber)))
