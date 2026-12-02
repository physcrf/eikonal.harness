;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `index.ts' carries the policy service, `session-mode.ts' the
;;;; mode vocabulary and the one write path, and `index.ts' re-exports the latter.
;;;;
;;;; Everything the module publishes is exported.  Seven names are imported rather
;;;; than reached through a package prefix: the two services this one registers
;;;; against, the log readers its fold and its write path use, the live agent whose
;;;; session the request-time contribution reads, and the two helpers that stand in
;;;; for a Node builtin.

(defpackage #:eikonal.harness.sandbox.sandbox-policy
  (:use #:cl)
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
  (:import-from #:eikonal.harness.core.session
                #:event-data
                #:event-type
                #:sandbox-mode-event-mode
                #:session-append
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:export
   ;; the service name
   #:+sandbox-policy-service-name+

   ;; the mode vocabulary and its one write path
   #:+sandbox-modes+
   #:sandbox-mode-p
   #:set-sandbox-mode

   ;; the policy service
   #:sandbox-policy
   #:sandbox-policy-default-mode
   #:sandbox-policy-workspace-root
   #:sandbox-policy-extra-roots
   #:sandbox-policy-resolve
   #:sandbox-policy-override-of

   ;; the refusals this module authors
   #:sandbox-policy-error
   #:sandbox-policy-error-code
   #:workspace-root-not-absolute-error
   #:unreachable-mode-error
   #:unreachable-mode-error-mode))
