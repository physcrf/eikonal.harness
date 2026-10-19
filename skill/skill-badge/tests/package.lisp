;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the plugin through its own package and the skill registry
;;;; through the ported seam: the summary, definition, invocation, and resource
;;;; accessors the two cases assert against.

(defpackage #:eikonal.harness.skill.skill-badge/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.skill.skill-badge
                #:+skill-badge-description+
                #:+skill-badge-plugin-name+
                #:+skill-badge-provider-name+
                #:+skill-badge-skill-name+
                #:assets-directory
                #:skill-badge)
  (:import-from #:cordis
                #:context-get
                #:context-plugin
                #:fiber-dispose
                #:make-context)
  (:import-from #:eikonal.harness.skill.skill
                #:+skills-service-name+
                #:skill-definition-content
                #:skill-invocation-policy-model-invocable
                #:skill-invocation-policy-user-invocable
                #:skill-registry
                #:skill-registry-get
                #:skill-registry-list
                #:skill-resource-base-kind
                #:skill-resource-base-path
                #:skill-summary-description
                #:skill-summary-invocation
                #:skill-summary-name
                #:skill-summary-provider
                #:skill-summary-resource-base
                #:skill-summary-source)
  (:export #:run-tests))
