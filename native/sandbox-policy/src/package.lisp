;;;; package.lisp --- package definition for the native sandbox policy home
;;;;
;;;; Port of EIKONAL.HARNESS.SANDBOX.SANDBOX-POLICY.  The package is the native
;;;; port's own; the native service protocol is USEd because SANDBOX-POLICY is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; Seven names are imported from the legacy module rather than re-authored,
;;;; because their identity is what makes the migration work:
;;;;
;;;;   +SANDBOX-POLICY-SERVICE-NAME+
;;;;     The key a consumer resolves the service by.  The adapter's `:provide'
;;;;     alist maps the native class's keyword onto this exact symbol, so both
;;;;     sides must name one key.
;;;;
;;;;   +SANDBOX-MODES+
;;;;     The closed mode vocabulary.  A second package spelling the same list
;;;;     would be a different object under EQ, and the source suite compares it
;;;;     against the same constant the legacy module advertises.
;;;;
;;;;   The three readers
;;;;     SANDBOX-POLICY-DEFAULT-MODE, -WORKSPACE-ROOT, and -EXTRA-ROOTS are CLOS
;;;;     accessors the legacy module defines.  The native class's slots use those
;;;;     exact symbols, so both the native protocol functions and the legacy ones
;;;;     (which read the same accessors) reach a native instance.  That is the
;;;;     return half of the bridge.
;;;;
;;;;   The refusal family
;;;;     The legacy service still signals these conditions and a consumer may
;;;;     catch them under either package.  Two packages spelling the same
;;;;     condition would be two classes, and no handler would catch the other one.
;;;;
;;;; The legacy internal accessor %PROJECTION-HANDLE is the fourth bridge anchor.
;;;; SANDBOX-POLICY-RESOLVE and -OVERRIDE-OF are ordinary functions in the legacy
;;;; module, so they cannot be specialized; they read the retained projection
;;;; handle through that accessor.  The native class therefore names its handle
;;;; slot with the legacy accessor, and both spellings of the protocol run over a
;;;; native instance.  The legacy system remains a dependency for exactly these
;;;; anchors until the tree row is swapped and it can retire.

(defpackage #:eikonal.harness.native.sandbox-policy
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                ;; the key a consumer resolves the service by
                #:+sandbox-policy-service-name+
                ;; the mode vocabulary, re-exported so the value is one object
                #:+sandbox-modes+
                ;; the readers both protocol spellings read
                #:sandbox-policy-default-mode
                #:sandbox-policy-workspace-root
                #:sandbox-policy-extra-roots
                ;; the refusal family the legacy module still signals
                #:sandbox-policy-error
                #:sandbox-policy-error-code
                #:workspace-root-not-absolute-error
                #:unreachable-mode-error
                #:unreachable-mode-error-mode)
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
  (:import-from #:eikonal.harness.core.session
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
   ;; the service name, identical to the legacy module's
   #:+sandbox-policy-service-name+

   ;; the mode vocabulary and its one write path
   #:+sandbox-modes+
   #:sandbox-mode-p
   #:set-sandbox-mode

   ;; the native service, its constructor, and its constructor arguments
   #:sandbox-policy
   #:make-sandbox-policy
   #:sandbox-policy-configuration
   #:sandbox-policy-context
   #:sandbox-policy-projections
   #:sandbox-policy-system-prompt
   #:sandbox-policy-default-mode
   #:sandbox-policy-workspace-root
   #:sandbox-policy-extra-roots
   #:sandbox-policy-resolve
   #:sandbox-policy-override-of
   #:sandbox-policy-disposers

   ;; the configuration
   #:+config-schema+
   #:validate-config

   ;; the rendered policy and the runtime-context name
   #:+policy-context-name+
   #:+mode-projection-key+
   #:render-policy-context

   ;; the refusals this module shares with its legacy anchor
   #:sandbox-policy-error
   #:sandbox-policy-error-code
   #:workspace-root-not-absolute-error
   #:unreachable-mode-error
   #:unreachable-mode-error-mode))
