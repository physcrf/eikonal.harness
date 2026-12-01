(defsystem "eikonal.harness.native.tool-fs"
  :description "The native fs_read tool: an injected filesystem capability"
  :long-description
  "P2's second slice (docs/native-roadmap.md): a filesystem capability behind a
native tool.  The capability is the port's own `file-system' object, injected as a
constructor argument; failures are the FS conditions that object raises, so the
registry's outcome projection decides the model-visible failure shape.

Whole-file text only (no line windowing, streaming threshold, image reads, or
`fs/observed' emit), registered under the native name `fs_read'.  The differences
are stated in src/index.lisp so the slice is not mistaken for parity with `read'."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               "eikonal.harness.native.config"
               "eikonal.harness.core.tools"
               "eikonal.harness.fs.fs"
               "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.tool-fs/tests"))))

(defsystem "eikonal.harness.native.tool-fs/tests"
  :description "FiveAM suite for the native fs_read tool"
  :depends-on ("eikonal.harness.native.tool-fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.tool-fs/tests '#:run-tests)))
