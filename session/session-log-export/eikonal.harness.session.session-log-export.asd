(defsystem "eikonal.harness.session.session-log-export"
  :description "Common Lisp port of the session log export's archive text and paths"
  :long-description
  "Port of @deepseek-ai/dsh-session-log-export's pure half: the canonical JSONL text of one
session, the archive filename, and the entry paths its images and files land under.

Not ported: the zip writer, the streaming generator, the lineage walk, and the HTTP route.

Components load in the order PACKAGE, ARCHIVE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.json" "eikonal.harness.core.session" "eikonal.harness.session.session-format")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "archive"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-log-export/tests"))))

(defsystem "eikonal.harness.session.session-log-export/tests"
  :description "FiveAM test suite for the session log export"
  :depends-on ("eikonal.harness.session.session-log-export" "fiveam" "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-log-export/tests '#:run-tests)))
