(defsystem "dsh.session.session-format-v0-to-v1"
  :description "Common Lisp port of the released v0 and v1 Session format codecs"
  :long-description
  "Port of @deepseek-ai/dsh-session-format-v0-to-v1 from TypeScript to Common Lisp.

The first released generation's frozen event inventory, the two physical codecs
that read it, and the logical validators that decide whether a detached artifact
is one a current build may construct a Session from.  A released log may carry a
packed Assistant row instead of one `assistant/chunk' per chunk, so the two
codecs decode that row into a compact run and leave its expansion to whoever
cannot handle the run itself.

`migration.ts' is a later batch of this port; the system therefore does not yet
carry the identity edge into v1, and nothing here depends on it."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.session.session-format"
               "dsh.util.values"
               "dsh.util.json"
               "dsh.util.home-paths")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "dispositions")
                             (:file "validation-helpers")
                             (:file "payload-validation")
                             (:file "validation")
                             (:file "codec")
                             (:file "relationships"))))
  :in-order-to ((test-op (test-op "dsh.session.session-format-v0-to-v1/tests"))))

(defsystem "dsh.session.session-format-v0-to-v1/tests"
  :description "FiveAM test suite for the released v0 and v1 format codecs"
  :depends-on ("dsh.session.session-format-v0-to-v1"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.session.session-format-v0-to-v1/tests '#:run-tests)))
