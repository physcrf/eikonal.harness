(defsystem "cordis-include"
  :description "Common Lisp port of the Cordis file-backed loader subtree"
  :long-description
  "Port of @deepseek-ai/cordis-plugin-include from TypeScript to Common Lisp.

An include is a loader entry tree backed by a configuration file: it reads the file,
applies the patch list its config carries, and keeps the entries it holds in step
with the file.  Its rows resolve plugin names through the loader that mounted it.

The file is Lisp data rather than YAML, read and never loaded, so a configuration
expression stays a node until the row that owns it activates.  Writing is
synchronous, there is no file watcher, and a port context carries no base URL, so a
nested include resolves its path through the enclosing tree; see src/include.lisp.

The patch semantics live in src/patches.lisp and are exported, because the original
shares them with its configuration tooling so that a dump of a configuration cannot
drift from what boots."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "cordis-loader" "cosmokit" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "patches")
                             (:file "include"))))
  :in-order-to ((test-op (test-op "cordis-include/tests"))))

(defsystem "cordis-include/tests"
  :description "FiveAM test suite for the Cordis include Common Lisp port"
  :depends-on ("cordis-include" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "patches")
                             (:file "include"))))
  :perform (test-op (operation component)
             (symbol-call '#:cordis-include/tests '#:run-tests)))
