(defsystem "dsh.boot.minimal-driver"
  :description "Common Lisp port of the minimal SDK driver: a tree, a socket, one turn"
  :long-description
  "Port of the portable core of `packages/bundle/sdk-minimal` and the JSON-RPC
surface a host drives it through, from TypeScript to Common Lisp.

Three parts, in load order:

  tree.lisp
    The minimal plugin tree as this port's plugin names, generated as Lisp data
    and mounted through DSH.BOOT.APP-BOOT.  It carries the rows a one-turn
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
               "dsh.boot.app-boot"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.util.closed-set"
               "dsh.core.tools"
               ;; The main Agent joins the deployment's live preset composition
               ;; before publication, so the driver reads the registry service.
               "dsh.preset.agent-preset-registry"
               "dsh.llm.deepseek-llm-api-extensions"
               "dsh.llm.llm"
               "dsh.llm.llm-retry"
               "dsh.llm.llm-deepseek"
               "dsh.sandbox.sandbox-policy"
               "dsh.session.session-projection"
               "dsh.shell.tool-bash-persistent"
               "dsh.subprocess.subprocess-local"
               "dsh.terminal.terminal"
               "dsh.terminal.terminal-bash"
               "dsh.util.crypto"
               "dsh.util.http"
               "dsh.util.json"
               "sb-bsd-sockets")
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
  :in-order-to ((test-op (test-op "dsh.boot.minimal-driver/tests"))))

(defsystem "dsh.boot.minimal-driver/tests"
  :description "FiveAM test suite for the minimal SDK driver port"
  :depends-on ("dsh.boot.minimal-driver"
               "dsh.util.test-support"
               "cordis"
               "cordis-timer"
               "dexador"
               "dsh.core.agent"
               "dsh.core.agent-loop"
               "dsh.core.session"
               "dsh.core.system-prompt"
               "dsh.util.closed-set"
               "dsh.core.tools"
               ;; The main Agent joins the deployment's live preset composition
               ;; before publication, so the driver reads the registry service.
               "dsh.preset.agent-preset-registry"
               "dsh.llm.deepseek-llm-api-extensions"
               "dsh.llm.llm"
               "dsh.sandbox.sandbox-policy"
               "dsh.session.session-projection"
               "dsh.subprocess.subprocess"
               "dsh.terminal.terminal"
               "dsh.util.json"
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
             (symbol-call '#:dsh.boot.minimal-driver/tests '#:run-tests)))
