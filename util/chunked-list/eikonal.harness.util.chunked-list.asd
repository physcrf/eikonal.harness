(defsystem "eikonal.harness.util.chunked-list"
  :description "Common Lisp port of the harness persistent chunked list"
  :long-description
  "Port of @deepseek-ai/dsh-chunked-list from TypeScript to Common Lisp.

APPEND-CHUNKED-LIST adds a value to a persistent list while copying at most one
64-value chunk, so every earlier list keeps its own values and every later one
shares the chunks it did not touch.  ITERATE-CHUNKED-LIST visits a list oldest
first without materializing it.  CHUNKED-LIST-SCHEMA validates a nonempty
checkpoint chain recursively, refusing an empty or oversized chunk and, when the
caller asks for it, an unknown key.

The original's `undefined` head is NIL here and its sometimes-absent `previous`
property is a NIL slot; nothing reads that distinction.  Its zod schema is a
native config schema, whose strictness the caller states at resolution time
rather than in the schema."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.config")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "chunked-list"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.chunked-list/tests"))))

(defsystem "eikonal.harness.util.chunked-list/tests"
  :description "FiveAM test suite for the harness chunked list Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.chunked-list" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "chunked-list"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.chunked-list/tests '#:run-tests)))
