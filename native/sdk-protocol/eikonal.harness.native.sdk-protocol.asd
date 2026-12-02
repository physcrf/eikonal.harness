(defsystem "eikonal.harness.native.sdk-protocol"
  :description "The DeepSeek Harness SDK wire protocol as a native system"
  :long-description
  "Native port of @deepseek-ai/dsh-sdk-protocol from TypeScript to Common Lisp.

The shared wire protocol for the harness SDK runtime: the newline-delimited
JSON-RPC 2.0 transport over byte streams, which both wire ends speak.  The
upstream package also declares the named request, result, and notification types;
that vocabulary lands with the first ported consumer (the codex subagent backend),
because no reader here would have an owner yet.

The package is the native port's own.  The transport class, its readers, and the
two condition families (JSON-RPC-RESPONSE-ERROR and JSON-RPC-TRANSPORT-ERROR)
are authored here rather than imported from a legacy package.  The module has no
Cordis plugin and no service: JSON-RPC-LINE-TRANSPORT is a plain class whose
constructor takes the two caller-owned streams, so there is no
`cordis:context-get', no define-service class, and no disposable effect here.
The transport's own reader thread is the only lifecycle, and CLOSE reports it.

One port-local difference is recorded in the transport file header: a request
blocks on a completion instead of answering a promise, and the reader is one
thread rather than stream listeners.

Components load in the order PACKAGE, TRANSPORT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.jobs"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "transport"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.sdk-protocol/tests"))))

(defsystem "eikonal.harness.native.sdk-protocol/tests"
  :description "FiveAM test suite for the native SDK wire protocol port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.sdk-protocol"
               "eikonal.harness.native.jobs"
               "eikonal.harness.util.json"
               "eikonal.harness.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.sdk-protocol/tests
                          '#:run-tests)))
