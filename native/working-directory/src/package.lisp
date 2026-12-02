;;;; package.lisp --- the native working-directory service
;;;;
;;;; Port of EIKONAL.HARNESS.SESSION.WORKING-DIRECTORY, retired into this package.
;;;; Every name the source module published is owned here: the service key, the
;;;; projection key, the operations, the accessors, and the refusal family.  A
;;;; consumer imports them from this package; there is no second package spelling
;;;; the same object.
;;;;
;;;; The service key is the symbol the tree row provides the native service under.
;;;; The tree's `:provide' alist maps the service to this exact symbol, so the key
;;;; is defined here rather than imported from an anchor system.

(defpackage #:eikonal.harness.native.working-directory
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-object
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.session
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
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:export
   ;; the native service and its reads
   #:working-directory-service
   #:make-working-directory-service
   #:working-directory-service-default-directory
   #:working-directory-service-context
   #:working-directory-service-projections
   #:working-directory-service-projection-handle
   #:working-directory-service-filesystem
   #:working-directory-service-prompts
   #:working-directory-service-configuration
   #:working-directory-service-warn
   #:working-directory-service-disposers

   ;; the consumer-facing operations
   #:working-directory-service-get
   #:working-directory-service-set
   #:working-directory-service-ensure

   ;; the service name and the row's inject spelling
   #:+working-directory-service-name+
   #:+working-directory-inject+
   #:+working-directory-context-name+

   ;; the durable projection
   #:+working-directory-projection-key+
   #:+config-schema+
   #:validate-config
   #:working-directory-projection-definition
   #:directory-or-null-p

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
