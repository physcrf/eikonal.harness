;;;; index.lisp --- mount the native skill registry seam inside a test tree
;;;;
;;;; The legacy seam was a Cordis service loaded by name.  The native seam is a
;;;; plain service the adapter mounts, provided under the same consumer-visible
;;;; key, so a test's `context-get' and the seam's entry points meet the same
;;;; object production code would.

(in-package #:eikonal.harness.test-support.skill-testkit)

(defun mount-native-skill
    (ctx &key configuration
              (key eikonal.harness.native.skill:+skills-service-name+))
  "Mount a native skill registry over CTX and answer (VALUES SERVICE FIBER).

CONFIGURATION is the row's own configuration plist; the service resolves and
validates its cache bound while it is constructed, so an unusable value signals
here rather than at the first lookup.  KEY is the consumer-visible key the
registry is provided under, +SKILLS-SERVICE-NAME+ by default, which is what the
legacy plugin and every consumer import name.

The native registry's own service name is what its constructor context knows it
by (`:SKILL-REGISTRY'); the adapter's `:provide' entry maps that name onto KEY.
A fixture that used to load the legacy plugin calls this instead."
  (let* ((service (eikonal.harness.native.skill:make-skill-registry
                   :context ctx
                   :configuration configuration))
         (name (eikonal.harness.native.service:service-name service)))
    (unless name
      (error "mount-native-skill: ~a has no service name; construct it with :NAME"
             service))
    (values
     service
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list service)
            :provide (list (cons name key)))))))
