;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with one source file that exports `name',
;;;; `inject', and `apply'.  A Common Lisp plugin is one DEFPLUGIN, so the three
;;;; are the plugin's declaration and the installer it names; the package
;;;; re-exports the provider vocabulary it registers with.

(defpackage #:eikonal.harness.skill.skill-badge
  (:use #:cl)
  (:import-from #:eikonal.harness.skill.skill
                #:+bundled-skill-rank+
                #:+skills-service-name+
                #:make-skill-candidate
                #:make-skill-definition
                #:make-skill-directory-base
                #:make-skill-invocation-policy
                #:skill-candidate-locator
                #:skill-provider
                #:skill-provider-get
                #:skill-provider-list
                #:skill-provider-name
                #:skill-registry-register-provider
                #:skill-summary-invocation)
  (:export
   #:+skill-badge-plugin-name+
   #:+skill-badge-provider-name+
   #:+skill-badge-skill-name+
   #:+skill-badge-description+
   #:+skill-badge-inject+
   #:assets-directory
   #:skill-body-path
   #:make-badge-candidate
   #:badge-skill-provider
   #:apply-skill-badge
   #:skill-badge))
