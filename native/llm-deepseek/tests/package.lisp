;;;; package.lisp --- test package
;;;;
;;;; The plugin's cases drive the LLM service, so its read surface is imported
;;;; rather than reached by a package prefix; everything else the suite touches
;;;; it touches the way the source files do, by prefix.

(defpackage #:eikonal.harness.native.llm-deepseek/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.llm-deepseek)
  (:import-from #:eikonal.harness.native.config
    #:validation-error)
  (:import-from #:eikonal.harness.native.llm
                #:llm-runtime
                #:llm-list-providers
                #:llm-list-models
                #:llm-list-configurable-providers
                #:llm-provider-retry-policy)
  (:export #:run-tests))
