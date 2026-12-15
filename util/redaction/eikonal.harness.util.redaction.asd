(defsystem "eikonal.harness.util.redaction"
  :description "Common Lisp credential redaction for persisted harness logs"
  :long-description
  "A small, reusable redaction pass for text and decoded JSON values.

REDACT-TEXT removes common credential spellings (Bearer tokens, `sk-...' keys,
and a few provider-shaped keys) and the literal values of secret-looking
environment variables.  REDACT-JSON-VALUE walks a decoded JSON value, redacting
strings and values under secret-named object fields without mutating the value
it was given.  The session JSONL writer applies it at its line-encoding seam, so
credential text never reaches a persisted session record while the in-memory
events stay untouched.

The environment scan is deliberately conservative about names: a variable whose
name looks like a secret (SECRET, TOKEN, PASSWORD, API_KEY, ...) contributes its
value only when that value is at least eight characters long.  A caller may bind
*REDACTION-SECRET-VALUES* to an explicit list, or to NIL to disable environment
scanning, for deterministic tests or a deployment with its own secret store."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cl-ppcre" "alexandria")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "redaction"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.redaction/tests"))))

(defsystem "eikonal.harness.util.redaction/tests"
  :description "FiveAM test suite for the harness credential redaction utility"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.redaction" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.redaction/tests '#:run-tests)))
