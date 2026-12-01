;;;; index.lisp --- mount the native goal service inside a test tree
;;;;
;;;; The legacy seam was a Cordis service a fixture plugged by class name; the
;;;; native seam is a plain service whose dependencies and capabilities are
;;;; constructor arguments.  This helper resolves the two services from the tree
;;;; the caller already mounted, constructs the goal service, and provides it
;;;; through the compat adapter under the legacy consumer-visible key, so a
;;;; fixture's `context-get' and protocol calls meet the same object production
;;;; code would.

(in-package #:eikonal.harness.test-support.goal-testkit)

(defun mount-native-goal
    (ctx &key config
           (agents nil agents-p)
           (projections nil projections-p)
           (await t)
           (provide t))
  "Mount the native goal service over CTX and answer (VALUES SERVICE FIBER).

AGENTS and PROJECTIONS default to the agent registry and the session-projection
registry CTX already provides; a case that exercises a refused construction passes
NIL explicitly (and usually AWAIT NIL) to see the failed fiber without
re-signalling it.  CONFIG is the deployment configuration, a plist whose
`:default-max-goal-rounds' is the cap a create request that omits its own gets.

The service's own name (its class keyword, `:GOAL-SERVICE') is what the adapter's
`:provide' entry maps onto +GOAL-SERVICE-NAME+, the key a consumer resolves and
the one the tree's row provides.  AWAIT re-signals a failed load, which is what
PLUG did; PROVIDE NIL mounts the service without publishing it, for a case that
drives the instance directly."
  (let* ((agents (if agents-p
                     agents
                     (cordis:context-get
                      ctx eikonal.harness.core.agent:+agents-service-name+)))
         (projections (if projections-p
                          projections
                          (cordis:context-get
                           ctx
                           eikonal.harness.native.session-projection:+session-projections-service-name+)))
         (service (eikonal.harness.native.goal:make-goal-service
                   :context ctx
                   :agents agents
                   :projections projections
                   :on (eikonal.harness.native.compat:listener-capability ctx)
                   :emit (eikonal.harness.native.compat:emitter-capability ctx)
                   :configuration config))
         (fiber
           (cordis:context-plugin
            ctx 'eikonal.harness.native.compat:native-context-plugin
            (list :services (list service)
                  :provide (when provide
                             (list (cons (eikonal.harness.native.service:service-name service)
                                         eikonal.harness.native.goal:+goal-service-name+)))))))
    (when (and await (eq :failed (cordis:fiber-state fiber)))
      (cordis:fiber-await fiber))
    (values service fiber)))
