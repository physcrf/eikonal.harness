;;;; package.lisp --- test package
;;;;
;;;; The native source package is imported from, because the provider, its
;;;; constructor, the runner vocabulary, the configuration entry points, and the
;;;; conditions are resolved by the names a consumer would read.  The sandbox seam
;;;; is imported from for the generic the provider implements, the service key it is
;;;; provided under, and the fail-closed condition.
;;;;
;;;; The seam's SANDBOX-PROVIDER class is NOT imported: the native class
;;;; implements SANDBOX-CONFINE without inheriting it, so no case may assert the
;;;; seam class as a supertype.  SERVICE-ACTIVATION-FAILED and its CAUSE are
;;;; imported because the compat adapter runs the native service lifecycle and a
;;;; refused configuration surfaces as the adapter's wrapper around the provider's
;;;; own condition; the fixture unwraps it so a case still asserts the refusal the
;;;; source suite named.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.sandbox-local/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.sandbox-local
                #:local-sandbox-provider
                #:make-local-sandbox-provider
                #:local-sandbox-provider-runner-command
                #:local-sandbox-provider-configured-runner-failure-signatures
                #:local-sandbox-provider-probe-timeout-ms
                #:local-sandbox-provider-selected-runner
                #:local-sandbox-provider-internals
                #:bwrap-profile-args
                #:+platform-chains+
                #:+static-enforcement+
                #:+denial-signatures+
                #:+runner-failure-rules+
                #:+default-probe-timeout-ms+
                #:platform
                #:platform-runner-chain
                #:default-probe-bwrap
                #:probe-status
                #:sandbox-local-error
                #:sandbox-local-error-code
                #:runner-signatures-without-runner-error
                #:runner-without-signatures-error
                #:invalid-runner-signature-error
                #:invalid-probe-timeout-error)
  (:import-from #:eikonal.harness.native.service
                #:service-activation-failed
                #:service-activation-failed-cause)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:+sandbox-service-name+
                #:sandbox-confine
                #:sandbox-unavailable-error
                #:+sandbox-unavailable-code+)
  (:export #:run-tests))
