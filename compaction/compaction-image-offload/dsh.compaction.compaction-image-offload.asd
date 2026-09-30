(defsystem "dsh.compaction.compaction-image-offload"
  :description "Common Lisp port of the harness compaction image-offload package"
  :long-description
  "Port of the pure half of @deepseek-ai/dsh-compaction-image-offload from
TypeScript to Common Lisp.

The one `image/offload` session message projection and its two pure helpers:
OFFLOAD-MESSAGE-IMAGES applies one durable decision's selected image
occurrences immutably, IMAGE-OFFLOAD-PROJECTION validates and reconstructs
the decision at the fold boundary (the pure interpreter DSH.CORE.SESSION's
`+message-projection-event-types+' lists `image/offload` for), and
OFFLOAD-OLDEST-IMAGES selects the oldest retained input-image occurrences in
current model-request order and records the decision on a session.

The original's plugin half — `index.ts`, the Cordis plugin that mounts the
recovery listeners on `agent/request-error` and `compaction/summary-error` —
is not ported: it needs @deepseek-ai/dsh-compaction, whose `compaction`
event vocabulary and summary seam are not ported yet.  `compaction/start`,
`compaction/end`, `compaction/summary`, and `compaction/prune` therefore
reach this build's `+known-session-event-types+' as ordinary event names with
no interpreter, and the pure projection half is the one part of the package
that can stand alone.  The plugin's own test cases are likewise not ported;
see the test file headers."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.core.session"
               "dsh.util.values")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "project-message")
                             (:file "projection")
                             (:file "image-offload")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.compaction.compaction-image-offload/tests"))))

(defsystem "dsh.compaction.compaction-image-offload/tests"
  :description "FiveAM test suite for the compaction image-offload port"
  :depends-on ("dsh.compaction.compaction-image-offload"
               "dsh.core.session"
               "dsh.llm.llm"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "projection")
                             (:file "image-offload"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.compaction.compaction-image-offload/tests
                          '#:run-tests)))
