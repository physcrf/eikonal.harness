;;;; package.lisp --- test package

(defpackage #:eikonal.harness.sandbox.sandbox-local/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.sandbox.sandbox-local
                #:local-sandbox-provider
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
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:+sandbox-service-name+
                #:sandbox-confine
                #:sandbox-unavailable-error
                #:+sandbox-unavailable-code+
                #:sandbox-provider)
  (:export #:run-tests))
