;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a case needs a
;;;; scope a row can be mounted into, through the prompt registry, the scope
;;;; store, and Cordis itself.

(defpackage #:dsh.preset.persona/tests
  (:use #:cl #:fiveam #:cordis)
  (:import-from #:dsh.preset.persona
                #:persona
                #:+config-schema+
                #:check-config
                #:register-persona)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:+persona-prefix-section+
                #:+persona-suffix-section+
                #:system-prompt
                #:system-prompt-section
                #:system-prompt-context
                #:system-prompt-variable
                #:system-prompt-assemble
                #:render-prompt)
  (:import-from #:dsh.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx
                #:scope-dispose)
  (:export #:run-tests))