(defsystem "eikonal.harness.util.output-retention"
  :description "Common Lisp port of the harness output retention library"
  :long-description
  "Port of @deepseek-ai/dsh-output-retention from TypeScript to Common Lisp.

ITEM-RETAINER bounds an ordered stream of logical units, keeping the first
MAX-ITEMS and counting the rest exactly.  TEXT-RETAINER bounds a byte-oriented
text stream, keeping a prefix, a suffix, or both, and trims a partial UTF-8
sequence at each cut so the returned text never carries a replacement character
the cut introduced.  DESCRIBE-OMITTED and FORMAT-RETENTION-NOTICE turn the
omission metadata into the standardized wording the library owns.

The retainers own only the mechanical question of what was kept and what was
omitted; tool semantics (grouping, line numbers, spill files, recovery words)
stay with the caller.  The original's `Uint8Array` is a (unsigned-byte 8) vector
here, and its `undefined` is NIL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "eikonal.harness.util.closed-set")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "debug-package")
                             (:file "debug-index")
                             (:file "package")
                             (:file "output-retention"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.output-retention/tests"))))

(defsystem "eikonal.harness.util.output-retention/tests"
  :description "FiveAM test suite for the harness output retention Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.output-retention" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "output-retention")
                             (:file "debug-test-package")
                             (:file "debug-test-suite")
                             (:file "debug-test-cases"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.output-retention/tests '#:run-tests)))
