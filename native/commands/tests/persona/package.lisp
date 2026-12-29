;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a case needs a
;;;; scope a row can be mounted into, through the prompt registry, the scope
;;;; store, and Cordis itself.

(defpackage #:eikonal.harness.native.persona/tests
  (:use #:cl #:fiveam #:host)
  (:import-from #:eikonal.harness.native.persona
                #:persona-config
                #:make-persona-config
                #:register-persona
                #:persona-service #:make-persona-service
                #:persona-service-context #:persona-service-prompts
                #:persona-service-configuration)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:+persona-prefix-section+
                #:+persona-suffix-section+
                #:system-prompt
                #:system-prompt-section
                #:system-prompt-context
                #:system-prompt-variable
                #:system-prompt-assemble
                #:render-prompt)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx
                #:scope-dispose)
  (:export #:run-tests))
