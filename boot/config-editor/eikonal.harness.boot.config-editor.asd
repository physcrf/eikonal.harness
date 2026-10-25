(defsystem "eikonal.harness.boot.config-editor"
  :description "Common Lisp port of the profile configuration editor's document"
  :long-description
  "Port of @deepseek-ai/dsh-config-editor from TypeScript to Common Lisp.

DOCUMENT.LISP is the editing half: the profile's patch layer as a list of loader
rows, reading it, setting one plugin's configuration, clearing it back to the
inherited layer, and writing it atomically.

Not ported yet: the service that finds the loader entry, validates through the
fiber's `internal/config' waterfall, reconciles the loaded profile, and rolls
back.  See log.md.

Components load in the order PACKAGE, DOCUMENT."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.boot.app-boot" "eikonal.harness.util.atomic-write" "eikonal.harness.boot.hmr" "cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "document")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.config-editor/tests"))))

(defsystem "eikonal.harness.boot.config-editor/tests"
  :description "FiveAM test suite for the configuration editor's document"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.boot.config-editor" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.config-editor/tests '#:run-tests)))
