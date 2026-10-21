;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `profiles.ts' carries the per-runner profile arguments,
;;;; `index.ts' the provider, and `index.ts' re-exports the former, so the module
;;;; is one namespace.
;;;;
;;;; EIKONAL.HARNESS.SANDBOX.SANDBOX is imported from rather than reached through a package
;;;; prefix: the base class, the generic the provider implements, the fail-closed
;;;; constructor, and the root resolver `confine' canonicalizes with are the four
;;;; members this module's whole seam is.  EIKONAL.HARNESS.UTIL.VALUES:ASSERT-NEVER is imported
;;;; for the runner dispatch's exhaustiveness guard, the counterpart of upstream's
;;;; `assertNever'.

(defpackage #:eikonal.harness.sandbox.sandbox-local
  (:use #:cl)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:sandbox-provider
                #:sandbox-confine
                #:make-sandbox-unavailable-error
                #:canonical-path)
  (:import-from #:eikonal.harness.util.values
                #:assert-never)
  (:export
   ;; the service
   #:local-sandbox-provider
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
   #:validate-config

   ;; the refusals this module authors
   #:sandbox-local-error
   #:sandbox-local-error-code
   #:runner-signatures-without-runner-error
   #:runner-without-signatures-error
   #:invalid-runner-signature-error
   #:invalid-probe-timeout-error))
