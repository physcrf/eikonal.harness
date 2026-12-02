;;;; package.lisp --- the native working-directory service
;;;;
;;;; Port of EIKONAL.HARNESS.SESSION.WORKING-DIRECTORY.  The package is the native
;;;; port's own.  Two names are shared with the legacy package on purpose:
;;;;
;;;;   +WORKING-DIRECTORY-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer resolves the service by, and two packages
;;;;     spelling the same name intern two different symbols.  The tree row maps
;;;;     the native service to this exact symbol through the adapter's `:provide'
;;;;     alist, so both sides must name one symbol.
;;;;
;;;;   the legacy accessors are specialized in SERVICE.LISP
;;;;     The legacy package's exported operations are plain functions over four
;;;;     generic slot accessors.  Consumers still call those functions with
;;;;     whatever the tree provides under the service name; the compatibility
;;;;     methods in SERVICE.LISP make every one of them work on this class
;;;;     unchanged until consumers switch their imports to this package.

(defpackage #:eikonal.harness.native.working-directory
  (:use #:cl #:eikonal.harness.native.service)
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
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-context
                #:system-prompt-get-context-order)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.session.working-directory
                #:+working-directory-service-name+)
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

   ;; the consumer-facing operations, under their legacy names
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
