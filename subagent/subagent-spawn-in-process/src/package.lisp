;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package exporting the plugin and its config schema; a
;;;; Common Lisp package has no subpath exports, so the plugin's name is what this
;;;; module publishes and everything else stays internal.
;;;;
;;;; The imports are the seam this backend registers a provider on and the shared
;;;; in-process driver it answers every start through.

(defpackage #:eikonal.harness.subagent.subagent-spawn-in-process
  (:use #:cl)
  (:import-from #:eikonal.harness.subagent.subagent
                #:+subagents-service-name+
                #:make-subagent-provider
                #:subagent-runtime-register-provider)
  (:import-from #:eikonal.harness.subagent.subagent
                #:start-in-process-run)
  (:export
   #:+spawn-provider-name+
   #:spawn-provider
   #:apply-subagent-spawn-in-process))
