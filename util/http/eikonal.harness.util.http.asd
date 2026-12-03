(defsystem "eikonal.harness.util.http"
  :description "Common Lisp port of the harness host HTTP transport"
  :long-description
  "The host's HTTP transport for `llm-deepseek'.

The original calls the platform's `fetch' at every request it makes, and this
port kept that as a value a host supplies.  This system is that value — one
function, of one request plist answering one response plist — written once so
that the seam has an implementation and so that a host need not write one.

There is no upstream package to mirror, which is why the name is a utility's:
the transport knows nothing of a model, of a message, or of a file, and its only
consumer supplies the vocabulary.  `util/json' is here for the same reason.

The library is dexador.  A redirect is not followed, a 4xx or 5xx is a response
rather than a failure, a streamed body is asked whether it is ready rather than
whether it can be listened on, and the body is decoded as UTF-8 with errors
suppressed; the source file headers say why each one is the shape the seam asks
for."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dexador" "chunga" "babel"
               "eikonal.harness.util.threads"
               ;; B2: the request's cancellation signal (abort-signal-aborted-p).
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "http"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.http/tests"))))

(defsystem "eikonal.harness.util.http/tests"
  :description "FiveAM test suite for the harness host HTTP transport"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.http" "eikonal.harness.native.llm-deepseek" "fiveam" "usocket"
               "bordeaux-threads" "babel" "chipz" "dexador")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "server")
                             (:file "transport")
                             (:file "seam"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.http/tests '#:run-tests)))
