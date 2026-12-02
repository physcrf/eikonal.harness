;;;; index.lisp --- mount the native sandbox policy service inside a test tree

(in-package #:eikonal.harness.test-support.sandbox-policy-testkit)

(defun %mounted-service (ctx name)
  "The service NAME mounted on CTX, or NIL when this composition mounts none.

HOST-SERVICE asks CTX and falls back to its root, which is the read a preset row
performs.  A missing optional service is a value here rather than a failed mount."
  (handler-case (eikonal.harness.native.compat:host-service ctx name)
    (error () nil)))

(defun mount-native-sandbox-policy (ctx &optional configuration
                                         &key projections system-prompt)
  "Mount the native sandbox policy service over CTX and answer (VALUES POLICY FIBER).

CONFIGURATION is the row's own configuration plist, the same shape the source
plugin's config channel took: `:MODE', `:WORKSPACE-ROOT', and `:EXTRA-ROOTS'.
PROJECTIONS defaults to the native session-projection registry already mounted on
CTX (by EIKONAL.HARNESS.TEST-SUPPORT.SESSION-PROJECTION-TESTKIT); it is the
service's mandatory injection.  SYSTEM-PROMPT defaults to the prompt registry
mounted on CTX when there is one, and is optional: a deployment may enforce a
policy without rendering it.

The instance is constructed from those services (never resolved through
`cordis:context-get') and mounted through the compat adapter's
NATIVE-CONTEXT-PLUGIN, whose `:provide' alist publishes it under
EIKONAL.HARNESS.NATIVE.SANDBOX-POLICY:+SANDBOX-POLICY-SERVICE-NAME+ — the exact
symbol a consumer resolves.  Disposing the answered fiber stops the native
context, which runs the service's DEACTIVATE and withdraws both registrations."
  (let ((projections (or projections
                         (%mounted-service
                          ctx eikonal.harness.native.session-projection:+session-projections-service-name+)))
        (system-prompt (or system-prompt
                           (%mounted-service
                            ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+))))
    (unless projections
      (error "mount-native-sandbox-policy: no session-projection registry mounted on ~a"
             ctx))
    (let ((policy (eikonal.harness.native.sandbox-policy:make-sandbox-policy
                   :configuration configuration
                   :context ctx
                   :projections projections
                   :system-prompt system-prompt)))
      (values
       policy
       (cordis:context-plugin
        ctx 'eikonal.harness.native.compat:native-context-plugin
        (list :services (list policy)
              :provide
              (list (cons :sandbox-policy
                          eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+))))))))
