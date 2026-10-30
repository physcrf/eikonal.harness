(defsystem "eikonal.harness.core.tool-executor-ptc"
  :description "Common Lisp port of the PTC tool executor plugin"
  :long-description
  "Port of @deepseek-ai/dsh-tool-executor-ptc from TypeScript to Common Lisp.

Upstream splits the PTC feature across two packages: `dsh-tools' keeps the
registry and the `run_code' transport factory (`src/ptc.ts'), while
`dsh-tool-executor-ptc' owns the executor that presents it, the generated-SDK
renderers, and the dispatch lane.  This system is the executor half.  The transport
stays in EIKONAL.HARNESS.CORE.TOOLS for now — the port merged those two files
deliberately (see that system's header) and the renderers and prompt sections still
live beside the mode plumbing they read; the system boundary is the one that matters
for composition, and it is the one a profile mounts.

What the system buys: selecting PTC is a row in the tree — exactly as the upstream
bundle mounts `tool-executor-ptc' — rather than a `mode' field inside the tool
registry."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.core.tools"
               ;; The executor requires a runtime provider: the plugin waits for it
               ;; rather than mounting a transport no backend can run.
               "eikonal.harness.ptc-runtime.ptc-runtime")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.tool-executor-ptc/tests"))))

(defsystem "eikonal.harness.core.tool-executor-ptc/tests"
  :description "FiveAM test suite for the PTC tool executor plugin"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.core.tool-executor-ptc"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.ptc-runtime.ptc-runtime"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.tool-executor-ptc/tests
                          '#:run-tests)))
