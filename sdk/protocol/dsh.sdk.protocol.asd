(defsystem "dsh.sdk.protocol"
  :description "Common Lisp port of the DeepSeek Harness SDK wire protocol"
  :long-description
  "Port of @deepseek-ai/dsh-sdk-protocol from TypeScript to Common Lisp.

The shared wire protocol for the harness SDK runtime: the newline-delimited
JSON-RPC 2.0 transport over byte streams, which both wire ends speak.  The
upstream package also declares the named request, result, and notification types;
that vocabulary lands with the first ported consumer (the codex subagent backend),
because no reader here would have an owner yet.

One port-local difference is recorded in the transport file header: a request
blocks on a completion instead of answering a promise, and the reader is one
thread rather than stream listeners."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.jobs.jobs"
               "dsh.util.crypto"
               "dsh.util.json"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "transport"))))
  :in-order-to ((test-op (test-op "dsh.sdk.protocol/tests"))))

(defsystem "dsh.sdk.protocol/tests"
  :description "FiveAM test suite for the SDK wire protocol port"
  :depends-on ("dsh.sdk.protocol"
               "dsh.jobs.jobs"
               "dsh.util.json"
               "dsh.util.timeout"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.sdk.protocol/tests '#:run-tests)))
