;;;; package.lisp --- package definition

(defpackage #:dsh.session.working-directory
  (:use #:cl)
  (:import-from #:dsh.core.session
                #:event-data
                #:event-type
                #:session-append
                #:session-header
                #:session-header-cwd)
  (:import-from #:dsh.core.agent
                #:agent-ctx
                #:agent-inject
                #:agent-session)
  (:import-from #:dsh.llm.llm
                #:create-user-message)
  (:import-from #:dsh.fs.fs
                #:+fs-service-name+
                #:file-system-process-path
                #:file-system-resolve
                #:file-system-stat)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:dsh.util.home-paths
                #:absolute-path-p)
  (:export
   #:working-directory-service
   #:working-directory-service-default-directory
   #:working-directory-service-get
   #:working-directory-service-set
   #:working-directory-service-ensure
   #:+working-directory-service-name+
   #:+working-directory-projection-key+
   ;; failures
   #:working-directory-error
   #:working-directory-error-code
   #:working-directory-empty-path-error
   #:working-directory-not-found-error
   #:working-directory-not-found-error-path
   #:working-directory-not-absolute-error
   #:working-directory-not-absolute-error-path
   #:working-directory-aborted-error
   #:working-directory-agent-required-error))
