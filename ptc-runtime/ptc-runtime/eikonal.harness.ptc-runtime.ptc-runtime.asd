(defsystem "eikonal.harness.ptc-runtime.ptc-runtime"
  :description "Common Lisp port of the harness PTC execution capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-ptc-runtime from TypeScript to Common Lisp.

The service definition for the seam that runs one model-written program against
host async bindings: the abstract PTC-RUNTIME service, plus the four exclusion
tables every backend shares so that a namespace list valid on one backend is
valid on all.

`types.ts' has no runtime counterpart.  Its eight declarations are properties of
plain objects crossing this seam, so there is no class to port and no declaration
to carry; the shapes are recorded on PTC-RUNTIME-RESOLVE and PTC-RUNTIME-RUN,
which are the two methods that read and write them, and accessors land with the
first consumer that reads one.  The module's only outside name, `SandboxMode', is
a type-level alias for three keywords and is spelled out in
PTC-RUNTIME-SANDBOX-MODE's docstring rather than imported.

No provider ships upstream and none ships here: the contract is exercised through
the smallest subclass that honors it.  See src/index.lisp for the deviations."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.ptc-runtime.ptc-runtime/tests"))))

(defsystem "eikonal.harness.ptc-runtime.ptc-runtime/tests"
  :description "FiveAM test suite for the PTC execution seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.ptc-runtime.ptc-runtime"
               "eikonal.harness.util.timeout"
               "uiop"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "reserved")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.ptc-runtime.ptc-runtime/tests '#:run-tests)))
