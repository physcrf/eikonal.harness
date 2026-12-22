(defsystem "eikonal.harness.util.crypto"
  :description "Common Lisp port of the harness base64 and UUID helpers"
  :long-description
  "Port of @deepseek-ai/dsh-util-crypto from TypeScript to Common Lisp, plus the
SHA-256 and HMAC-SHA-256 primitives this port needs and Node supplies upstream.

BYTES-TO-BASE64 encodes an octet vector as canonical base64, and RANDOM-UUID
mints an RFC 9562 version 4 identifier from the system random source.
RANDOM-OCTETS is the draw underneath it, exported for callers that need random
bytes of their own.

The original exists because crypto.randomUUID is a secure-context Web API that a
page served over plain HTTP does not have, while crypto.getRandomValues is
available everywhere.  There is no such gap here: /dev/urandom is always
readable, so the module reduces to these helpers.  Its chunked encoding is
also not needed, that loop existing to keep a spread call under the argument
limit."
  :version "1.0.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "crypto")
                             (:file "sha256"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.crypto/tests"))))

(defsystem "eikonal.harness.util.crypto/tests"
  :description "FiveAM test suite for the harness crypto Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.crypto" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.crypto/tests '#:run-tests)))
