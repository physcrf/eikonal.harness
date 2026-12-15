(defpackage #:eikonal.harness.api
  (:use #:cl)
  ;; The API's public surface is the ten entries below.  The macro is imported
  ;; because callers expand it; no native service name, condition or other
  ;; internal symbol is leaked through this package.
  (:import-from #:eikonal.harness.native.tools #:define-tool)
  (:export
   #:open-session
   #:run-turn
   #:register-tool
   #:on-event
   #:set-approval-policy
   #:flush-session-store
   #:define-context-provider
   #:context-sections
   #:context-prompt
   #:define-tool))
