(defpackage #:eikonal.harness.native.context-provider
  (:use #:cl)
  (:export
   #:context-provider #:context-provider-p
   #:context-provider-name #:context-provider-priority
   #:context-provider-max-tokens #:context-provider-collect
   #:make-context-provider
   #:define-context-provider
   #:register-context-provider
   #:context-providers
   #:context-provider-find
   #:context-section #:context-section-p
   #:context-section-name #:context-section-text #:context-section-tokens
   #:make-context-section
   #:context-sections
   #:context-prompt
   #:*context-providers*))
