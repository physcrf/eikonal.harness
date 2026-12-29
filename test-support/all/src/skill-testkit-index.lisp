;;;; index.lisp --- mount the native skill registry seam inside a test tree
;;;;
;;;; The seam is a plain native service mounted through the host and provided
;;;; under the consumer-visible key, so a test's `host-service' read and the
;;;; seam's entry points meet the same object production code would.

(in-package #:eikonal.harness.test-support.skill-testkit)

(defun mount-native-skill
    (ctx &key configuration
              (key eikonal.harness.native.skill:+skills-service-name+))
  "Mount a native skill registry over CTX and answer (VALUES SERVICE FIBER).

CONFIGURATION is the row's own configuration plist, which the fixture turns into
the composition's SKILL-REGISTRY-CONFIG; the service resolves and validates its
cache bound while it is constructed, so an unusable value signals here rather than
at the first lookup.  KEY is the consumer-visible key the
registry is provided under, +SKILLS-SERVICE-NAME+ by default, which is the name
every consumer imports.

The native registry's own service name is what its constructor context knows it
by (`:SKILL-REGISTRY'); the adapter's `:provide' entry maps that name onto KEY.
A fixture that used to load the plugin by name calls this instead."
  (let* ((service (eikonal.harness.native.skill:make-skill-registry
                   :context ctx
                   :configuration
                   (eikonal.harness.native.skill:make-skill-registry-config
                    configuration)))
         (name (eikonal.harness.native.service:service-name service)))
    (unless name
      (error "mount-native-skill: ~a has no service name; construct it with :NAME"
             service))
    (values
     service
     (host:context-mount-bundle ctx (list service) :provide (list (cons name key))))))
