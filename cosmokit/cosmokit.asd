(defsystem "cosmokit"
  :description "Common Lisp port of the Cosmokit utilities Schemastery reads"
  :long-description
  "Port of the parts of Cosmokit that its callers read: the binary helpers, the
object, cloning and equality utilities Schemastery depends on, and the two Time
formatters the console logger exporter renders with.

The array and string modules are deferred until a caller needs them.  Cosmokit
has no dependencies upstream, and this system keeps that property: the Time
members the exporter reads need no regular expressions, because `parseTime` --
the only member that would -- has no caller anywhere upstream."
  :version "1.0.0"
  :license "MIT"
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "misc")
                             (:file "types")
                             (:file "time"))))
  :in-order-to ((test-op (test-op "cosmokit/tests"))))

(defsystem "cosmokit/tests"
  :description "FiveAM test suite for the Cosmokit Common Lisp port"
  :depends-on ("cosmokit" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "misc")
                             (:file "types")
                             (:file "time"))))
  :perform (test-op (operation component)
             (symbol-call '#:cosmokit/tests '#:run-tests)))
