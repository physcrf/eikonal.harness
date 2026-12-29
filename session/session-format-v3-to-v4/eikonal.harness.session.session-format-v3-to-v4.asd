(defsystem "eikonal.harness.session.session-format-v3-to-v4"
  :description "Common Lisp port of the harness Session V3-to-V4 format edge"
  :long-description
  "Port of @deepseek-ai/dsh-session-format-v3-to-v4 from TypeScript to Common Lisp.

This system is landing the package's row-level layer first.  MAP-EVENT-MESSAGES
walks only the message positions a first-party event declares and answers the same
event when nothing changed; REWRITE-V3-MESSAGE-SOURCE lifts a released V3 `plugin'
wrapper into the producer-owned kind V4 records; LIFT-TOOL-RESULT promotes a V3
wrapper `tool/result' into the first-class `tool' message V4 records;
MIGRATE-V3-EVENT-CONTENT namespaces the content tags V4 does not define and refuses
a V3 request tool carrying `deferLoading'; and the five admission checks refuse a
retained wrapper (in a native message or a parsed row), a malformed system message,
retired syntax, and a malformed developer message or deferred tool schema.
REMAP-V3-REFERENCES renumbers a first-party event's local references after an
interrupted-turn insertion, NAMESPACE-V3-OPAQUE-EVENT keeps an unknown ignorable
event outside the fixed V3 vocabulary opaque, and ASSERT-V4-FORK-RESULT validates
the deterministic not-started results a fork appends.  CATALOG-FACT and its
child-evidence readers validate the facts a parent's catalog is completed from, and
ASSERT-V4-LIFECYCLE-RELATIONSHIPS walks an artifact's turn, step, surface, tool,
compaction, retry, command, title, and developer-header relationships in order.

The adjacent migration is included: the header-only declaration refuses a stage
(restoration requires explicit child evidence), and CREATE-SESSION-FORMAT-V3-TO-V4
binds that evidence and converts a released V3 stream, appending the catalog facts
its historical children contribute.  The V4 reader and current encoder keep the
released second generation's physical framing and add the native row admission.

The assembly — the adjacent migration, the released V3 reader, the V4 codec, and
catalog completion with child facts — lands in this same system in a later batch,
which is why the export list grows with it rather than promising a surface that
does not exist yet.  After that assembly landed, the system also hosts the native
v4-to-v5 edge and the catalog that composes every edge; see
docs/session-format.md for the native format."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "sb-md5"
               "eikonal.harness.native.llm"
               "eikonal.harness.util.json"
               "eikonal.harness.util.json"
               "eikonal.harness.native.session"
               "eikonal.harness.native.compaction-basic")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "format-package")
                             (:file "format-error")
                             (:file "format-json")
                             (:file "format-filename")
                             (:file "format-types")
                             (:file "format-context")
                             (:file "format-chain")
                             (:file "format-catalog")
                             (:file "v0-package")
                             (:file "v0-dispositions")
                             (:file "v0-validation-helpers")
                             (:file "v0-validation")
                             (:file "v0-payload-validation")
                             (:file "v0-relationships")
                             (:file "v0-migration")
                             (:file "v0-codec")
                             (:file "v1-package")
                             (:file "v1-helpers")
                             (:file "v1-validation")
                             (:file "v1-dispositions")
                             (:file "v1-migration")
                             (:file "v1-codec")
                             (:file "v2-package")
                             (:file "v2-helpers")
                             (:file "v2-references")
                             (:file "v2-validation")
                             (:file "v2-payload")
                             (:file "v2-migration")
                             (:file "v2-codec")
                             (:file "package")
                             (:file "helpers")
                             (:file "sources")
                             (:file "message-sources")
                             (:file "content")
                             (:file "developer")
                             (:file "references")
                             (:file "fork-result")
                             (:file "extension-identities")
                             (:file "facts")
                             (:file "relationships")
                             (:file "tool-role")
                             (:file "validation")
                             (:file "migration")
                             (:file "codec")
                             (:file "system-message")
                             (:file "retired-syntax")
                             (:file "v5-migration")
                             (:file "v5-codec")
                             (:file "catalog-package")
                             (:file "catalog-errors")
                             (:file "catalog-message-projections")
                             (:file "catalog-current")
                             (:file "catalog-index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.session.session-format-v3-to-v4/tests"))))

(defsystem "eikonal.harness.session.session-format-v3-to-v4/tests"
  :description "FiveAM test suite for the Session V3-to-V4 format edge"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.session.session-format-v3-to-v4" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "format-test-package")
                             (:file "format-test-suite")
                             (:file "format-test-filename")
                             (:file "format-test-json")
                             (:file "format-test-chain")
                             (:file "format-test-catalog")
                             (:file "v0-test-package")
                             (:file "v0-test-suite")
                             (:file "v1-test-package")
                             (:file "v1-test-suite")
                             (:file "v1-test-codec")
                             (:file "v1-test-validation")
                             (:file "v1-test-migration")
                             (:file "v2-test-package")
                             (:file "v2-test-suite")
                             (:file "v2-test-payload")
                             (:file "v2-test-codec")
                             (:file "v2-test-migration")
                             (:file "sources")
                             (:file "message-sources")
                             (:file "content")
                             (:file "developer")
                             (:file "references")
                             (:file "fork-result")
                             (:file "extension-identities")
                             (:file "facts")
                             (:file "relationships")
                             (:file "tool-role")
                             (:file "validation")
                             (:file "migration")
                             (:file "codec")
                             (:file "system-message")
                             (:file "retired-syntax")
                             (:file "catalog-test-package")
                             (:file "catalog-test-suite")
                             (:file "catalog-test-catalog")
                             (:file "catalog-test-current")
                             (:file "catalog-test-preset-migration"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.session.session-format-v3-to-v4/tests '#:run-tests)))
