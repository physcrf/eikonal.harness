;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.session.working-directory
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-type
                #:session-append
                #:session-header
                #:session-header-cwd
                #:working-directory-change-event-cwd)
  (:import-from #:eikonal.harness.native.agent
                #:agent-ctx
                #:agent-inject
                #:agent-session)
  (:import-from #:eikonal.harness.native.llm
                #:make-user-message)
  (:import-from #:eikonal.harness.native.fs
                #:+fs-service-name+
                #:file-system-process-path
                #:file-system-resolve
                #:file-system-stat)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:make-projection-definition
                #:session-projection-registry-register
                #:session-projection-registry-state-of
                #:projection-handle-state-of)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:eikonal.harness.util.home-paths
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
