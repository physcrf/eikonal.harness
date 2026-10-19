;;;; package.lisp --- package definition

(defpackage #:dsh.llm.llm-deepseek-api-key
  (:use #:cl)
  (:import-from #:dsh.llm.llm-deepseek
                #:resolve-adapter-options
                #:+default-api-key-env+
                #:connection-api-key-env)
  (:import-from #:dsh.credentials.credentials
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
