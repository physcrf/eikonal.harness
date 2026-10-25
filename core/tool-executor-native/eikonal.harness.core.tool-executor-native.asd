(defsystem "eikonal.harness.core.tool-executor-native"
  :description "Common Lisp port of the native tool executor plugin"
  :long-description
  "Port of @deepseek-ai/dsh-tool-executor-native from TypeScript to Common Lisp.

Upstream's package is thirty-five lines: the executor itself is a thin shell over
the shared batch scheduler, and its whole job is to state that the deployment runs
native function calling.  This system is the same shell — the class it instantiates
lives in EIKONAL.HARNESS.CORE.TOOLS, because that is where the batch and the
registry it drives are, and a separate copy here would be a second implementation
of the same two methods.

What the system buys is the composition: a profile mounts it by name, exactly as
the upstream bundle mounts `tool-executor-native', so selecting the execution form
is a row in the tree rather than a configuration flag inside the tool registry."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.core.tools")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.tool-executor-native/tests"))))

(defsystem "eikonal.harness.core.tool-executor-native/tests"
  :description "FiveAM test suite for the native tool executor plugin"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.core.tool-executor-native"
               "eikonal.harness.core.tools"
               "eikonal.harness.core.system-prompt"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.tool-executor-native/tests
                          '#:run-tests)))
