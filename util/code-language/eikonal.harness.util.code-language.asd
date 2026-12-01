(defsystem "eikonal.harness.util.code-language"
  :description "Common Lisp port of the harness file-extension to language table"
  :long-description
  "Port of @deepseek-ai/dsh-util-code-language from TypeScript to Common Lisp.

LANGUAGE-FOR-PATH maps a filename or path to the canonical grammar id of its
extension, case-insensitively and for both path separators.  READ-LANG-HINT-FOR-PATH
projects the short `lang' id the Host read card persists over the same table.
+CODE-HIGHLIGHT-EXTENSIONS+ lists every recognized suffix once, in table order.

The original shares this table between the Client's Code preview and the Host read
tool.  This checkout has no Client, so the read-card projection is the consumer
this port keeps; the table is identical so a future surface can use it unchanged."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "table")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.code-language/tests"))))

(defsystem "eikonal.harness.util.code-language/tests"
  :description "FiveAM test suite for the harness code-language Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.code-language" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "code-language"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.code-language/tests '#:run-tests)))
