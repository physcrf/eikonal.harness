;;;; eikonal.harness.boot.minimal-driver.asd --- the minimal profile's process host
;;;;
;;;; The profile itself (tree, configuration, boot/dispose) is
;;;; EIKONAL.HARNESS.BOOT.MINIMAL; the turn API is EIKONAL.HARNESS.BOOT.TURN.
;;;; This system is only the host that serves them from a process: a TCP socket,
;;;; an interactive terminal, and the START/STOP/MAIN entry points.
;;;;
;;;; It used to be all three in one system, which meant an in-process host (the
;;;; editor) compiled a socket server and the SBCL POSIX layer just to drive one
;;;; turn.  Splitting the three apart is what lets the editor depend on the turn
;;;; API and the two trees without pulling the process host in.

(defsystem "eikonal.harness.boot.minimal-driver"
  :description "The minimal profile's process host: JSON-RPC over TCP and an interactive terminal"
  :long-description
  "The two transports that serve the minimal profile from a process, plus the
START/STOP/MAIN entry points that own one.

SERVER.LISP is a newline-delimited JSON-RPC 2.0 server over a real TCP socket,
built on SBCL's own `sb-bsd-sockets'.  TERMINAL.LISP is the interactive entry.
INDEX.LISP parses options, boots the tree through BOOT/MINIMAL, and hands the
caller the root context, the bound port or terminal, and a stop function.

A host in the same image does not need any of this: it depends on
BOOT/MINIMAL and BOOT/TURN directly.  This package does not re-export their
symbols; a caller imports the package that owns what it needs."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.boot.minimal"
               "eikonal.harness.boot.turn"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.json"
               "sb-bsd-sockets"
               "sb-posix"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "terminal")
                             (:file "server")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.minimal-driver/tests"))))

(defsystem "eikonal.harness.boot.minimal-driver/tests"
  :description "FiveAM test suite for the minimal profile, its turn API, and its process host"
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
                             (:file "e2e"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.minimal-driver/tests '#:run-tests)))
