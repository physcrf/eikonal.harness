;;;; index.lisp --- mount the native tool registry inside a test tree
;;;;
;;;; The seam is a plain native service the fixture mounts through the host.  The
;;;; native seam is a plain service the adapter mounts, provided under the same
;;;; consumer-visible key, so a fixture's `host-service' read and protocol calls meet
;;;; the same object production code would.

(in-package #:eikonal.harness.test-support.tools-testkit)

(defun warn-capability (ctx)
  "A function (CONTROL &REST ARGS) logging at WARN through CTX's logger.

The registry names no framework logger: this is the host's warning sink, taken as a
constructor argument, exactly as the tree's hosted rule supplies it."
  (let ((logger (host:context-logger ctx)))
    (lambda (control &rest arguments)
      (apply #'host:logger-warn logger control arguments))))

(defun mount-native-tool-runtime
    (ctx &key configuration system-prompt ptc-runtime sandbox-policy
              approval working-directory
              (provide t)
              (await t))
  "Mount the native tool registry over CTX and answer (VALUES SERVICE FIBER).

CONFIGURATION is the row's own configuration plist; the testkit builds the config
object through the wrapper that refuses the removed fields.  SYSTEM-PROMPT is the prompt registry the schema provider
registers with; it defaults to the instance CTX's tree provides, because every
composition that mounts a tool registry mounts a prompt registry first.  The four
capability seams — PTC-RUNTIME, SANDBOX-POLICY, APPROVAL, and
WORKING-DIRECTORY — are optional constructor arguments and default to NIL, the
documented degrade for a deployment that mounts none of them.

PROVIDE NIL mounts the service without publishing it, for a case that drives the
instance directly.  AWAIT re-signals a failed load, which is what the fixtures'
PLUG did.

The native registry's own service name is what its constructor context knows it
by (`:TOOL-RUNTIME-SERVICE'); the adapter's `:provide' entry maps that name onto
+TOOL-RUNTIME-SERVICE-NAME+, the key a consumer resolves and the one the tree's
row provides."
  (let* ((prompts (or system-prompt (host-service ctx +system-prompt-service-name+)))
         (service (make-tool-runtime-service
                   :context ctx
                   :system-prompt prompts
                   :configuration
                   (eikonal.harness.native.tools:make-tool-runtime-config
                    configuration)
                   :ptc-runtime ptc-runtime
                   :sandbox-policy sandbox-policy
                   :approval approval
                   :working-directory working-directory
                   :warn (warn-capability ctx)))
         (fiber
           (host:context-mount-bundle ctx (list service) :provide (when provide
                             (list (cons :tool-runtime-service
                                         +tool-runtime-service-name+))))))
    (when (and await (eq :failed (host:fiber-state fiber)))
      (host:fiber-await fiber))
    (values service fiber)))
