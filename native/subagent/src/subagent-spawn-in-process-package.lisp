;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package exporting the plugin and its config schema; a
;;;; Common Lisp package has no subpath exports, so the names this module
;;;; publishes are the backend's provider, its configuration, and its native
;;;; service; everything else stays internal.
;;;;
;;;; The imports are the seam this backend registers a provider on and the shared
;;;; in-process driver it answers every start through.  The subagent runtime
;;;; arrives as a constructor argument, so no service name is imported: this
;;;; module never looks a service up.

(defpackage #:eikonal.harness.native.subagent-spawn-in-process
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.subagent
                #:make-subagent-provider
                #:start-in-process-run
                #:subagent-runtime-register-provider)
  (:export
   #:+spawn-provider-name+
   #:subagent-spawn-in-process-config
   #:make-subagent-spawn-in-process-config
   #:subagent-spawn-in-process-config-provider-name
   #:spawn-provider
   #:apply-subagent-spawn-in-process
   #:subagent-spawn-in-process-service
   #:make-subagent-spawn-in-process-service
   #:subagent-spawn-in-process-service-runtime
   #:subagent-spawn-in-process-service-configuration))
