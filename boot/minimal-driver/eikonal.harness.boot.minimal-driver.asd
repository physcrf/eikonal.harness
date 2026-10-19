(defsystem "eikonal.harness.boot.minimal-driver"
  :description "Common Lisp port of the minimal SDK driver: a tree, a socket, one turn"
  :long-description
  "Port of the portable core of `packages/bundle/sdk-minimal` and the JSON-RPC
surface a host drives it through, from TypeScript to Common Lisp.

Three parts, in load order:

  tree.lisp
    The minimal plugin tree as this port's plugin names, generated as Lisp data
    and mounted through EIKONAL.HARNESS.BOOT.APP-BOOT.  It carries the rows a one-turn
    agent needs and none of the optional producers upstream's bundle lists.

  server.lisp
    A newline-delimited JSON-RPC 2.0 server over a real TCP socket, built on
    SBCL's own `sb-bsd-sockets`.  One request per line, one response per line,
    and each request answered synchronously on the accept thread.

  index.lisp
    START and STOP: write the tree file, boot it, bind the socket, and hand the
    caller the root context, the bound port, and a stop function.

The upstream bundle is a `cordis.patch.yml` overlay, not a program, and the
transport it feeds lives in a Node process.  This system is the smallest complete
driver: it owns the composition, the socket, and the turn."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "cordis-timer"
               "eikonal.harness.boot.app-boot"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.session"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.util.closed-set"
               "eikonal.harness.core.tools"
               ;; The main Agent joins the deployment's live preset composition
               ;; before publication, so the driver reads the registry service.
               "eikonal.harness.preset.agent-preset-registry"
               "eikonal.harness.llm.deepseek-llm-api-extensions"
               "eikonal.harness.llm.llm"
               "eikonal.harness.llm.llm-retry"
               "eikonal.harness.llm.llm-deepseek"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.shell.tool-bash-persistent"
               "eikonal.harness.subprocess.subprocess-local"
               "eikonal.harness.terminal.terminal"
               "eikonal.harness.terminal.terminal-bash"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.http"
               "eikonal.harness.util.json"
               "sb-bsd-sockets"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "tree")
                             (:file "deployment")
                             (:file "terminal")
                             (:file "server")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.minimal-driver/tests"))))

(defsystem "eikonal.harness.boot.minimal-driver/tests"
  :description "FiveAM test suite for the minimal SDK driver port"
  :depends-on ("eikonal.harness.boot.minimal-driver"
               "eikonal.harness.util.test-support"
               "cordis"
               "cordis-timer"
               "dexador"
               "eikonal.harness.core.agent"
               "eikonal.harness.core.agent-loop"
               "eikonal.harness.core.session"
               "eikonal.harness.core.system-prompt"
               "eikonal.harness.util.closed-set"
               "eikonal.harness.core.tools"
               ;; The main Agent joins the deployment's live preset composition
               ;; before publication, so the driver reads the registry service.
               "eikonal.harness.preset.agent-preset-registry"
               "eikonal.harness.llm.deepseek-llm-api-extensions"
               "eikonal.harness.llm.llm"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.session.session-projection"
               "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.terminal.terminal"
               "eikonal.harness.util.json"
               "sb-bsd-sockets"
               "sb-posix"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "tree")
                             (:file "server")
                             (:file "terminal")
                             (:file "e2e")
                             (:file "contract"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.minimal-driver/tests '#:run-tests)))
