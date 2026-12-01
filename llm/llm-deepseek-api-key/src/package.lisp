;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.llm.llm-deepseek-api-key
  (:use #:cl)
  (:import-from #:eikonal.harness.native.llm-deepseek
                #:resolve-adapter-options
                #:+default-api-key-env+
                #:connection-api-key-env)
  (:import-from #:eikonal.harness.credentials.credentials
                #:credential-ref)
  (:export
   #:+provider+
   #:+display-name+
   #:+plugin-name+
   #:plain-options
   #:resolve-api-key
   #:authentication-headers
   #:missing-credential-message
   #:provider-registration))
