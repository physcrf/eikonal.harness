(defsystem "dsh.settings.settings-file"
  :description "Common Lisp port of the file-backed settings provider"
  :long-description
  "Port of @deepseek-ai/dsh-settings-file from TypeScript to Common Lisp.

One JSON document under the user's harness home carries every namespace section.
Every write re-reads the document under a cross-process writer lock before
patching it, so a sibling section another process wrote — or a hand edit this
process has not observed yet — is never resurrected over, and the replacement is
atomic and owner-only.

Two parts of the original are not ported, and both are recorded as boundaries.
The `chokidar` watcher and its `watch`/`debounceMs` configuration are gone,
because this port has no file watcher anywhere; an external edit is therefore
folded in when the next write reconciles from disk rather than hot-published on
arrival.  And the YAML reader and its comment-preserving leaf-level diff are gone,
because this port has no YAML library; the document is JSON, and a section is
written by replacing it.  See src/index.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.settings.settings" "dsh.util.json" "dsh.util.atomic-write"
               "dsh.util.home-paths" "schemastery" "cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.settings.settings-file/tests"))))

(defsystem "dsh.settings.settings-file/tests"
  :description "FiveAM test suite for the file-backed settings provider Common Lisp port"
  :depends-on ("dsh.settings.settings-file" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "file"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.settings.settings-file/tests '#:run-tests)))
