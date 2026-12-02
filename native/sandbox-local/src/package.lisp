;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `profiles.ts' carries the per-runner profile arguments,
;;;; `index.ts' the provider, and `index.ts' re-exports the former, so the module
;;;; is one namespace.
;;;;
;;;; EIKONAL.HARNESS.SANDBOX.SANDBOX is imported from rather than reached through a
;;;; package prefix: the generic the provider implements, the fail-closed
;;;; constructor, and the root resolver `confine' canonicalizes with are the
;;;; members this module's whole seam is.  The seam's abstract SANDBOX-PROVIDER
;;;; class is deliberately NOT imported: it is a `cordis:service', and a native
;;;; service that inherited it would be activated a second time by the adapter
;;;; that provides it under the seam's key (docs/migration-playbook.md §2.6).
;;;; This module implements SANDBOX-CONFINE directly on its native class, which is
;;;; the same protocol a consumer calls.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.SERVICE is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.
;;;; EIKONAL.HARNESS.UTIL.VALUES:ASSERT-NEVER is imported for the runner dispatch's
;;;; exhaustiveness guard, the counterpart of upstream's `assertNever'.

(defpackage #:eikonal.harness.native.sandbox-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:schema-array
                #:schema-default
                #:schema-natural
                #:schema-object
                #:schema-string
                #:schema-validate
                #:validation-error)
  (:import-from #:eikonal.harness.native.sandbox
                #:sandbox-confine
                #:make-sandbox-unavailable-error
                #:canonical-path)
  (:import-from #:eikonal.harness.util.values
                #:assert-never)
  (:export
   ;; the native service and its constructor
   #:local-sandbox-provider
   #:make-local-sandbox-provider
   #:local-sandbox-provider-configuration
   #:local-sandbox-provider-runner-command
   #:local-sandbox-provider-configured-runner-failure-signatures
   #:local-sandbox-provider-probe-timeout-ms
   #:local-sandbox-provider-selected-runner
   #:local-sandbox-provider-internals

   ;; the bwrap dialect
   #:bwrap-profile-args

   ;; the runner vocabulary and its selection
   #:+platform-chains+
   #:+static-enforcement+
   #:+denial-signatures+
   #:+runner-failure-rules+
   #:+default-probe-timeout-ms+
   #:platform-runner-chain
   #:platform
   #:default-probe-bwrap
   #:probe-status

   ;; the configuration
   #:+config-schema+
   #:validate-config
   #:resolve-configuration

   ;; the refusals this module authors
   #:sandbox-local-error
   #:sandbox-local-error-code
   #:runner-signatures-without-runner-error
   #:runner-without-signatures-error
   #:invalid-runner-signature-error
   #:invalid-probe-timeout-error))
