(defsystem "eikonal.harness.boot.plugin-compatibility"
  :description "Common Lisp port of the plugin dsh-requirement admission"
  :long-description
  "Port of @deepseek-ai/dsh-app-boot's plugin-compatibility from TypeScript to
Common Lisp.

RANGE.LISP is the SemVer range grammar a plugin manifest writes (comparators,
caret, tilde, hyphen ranges, alternatives, wildcards) with prereleases
participating.  COMPATIBILITY.LISP decides a manifest's dsh requirements and words
the warning.

Not ported: the package.json reading that supplies the runtime version, which an
image states for itself.  See log.md.

Components load in the order PACKAGE, RANGE, COMPATIBILITY."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "range")
                             (:file "compatibility"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.plugin-compatibility/tests"))))

(defsystem "eikonal.harness.boot.plugin-compatibility/tests"
  :description "FiveAM test suite for the plugin compatibility port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.boot.plugin-compatibility" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.plugin-compatibility/tests '#:run-tests)))
