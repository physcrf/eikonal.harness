(defsystem "eikonal.harness.boot.minimal"
  :description "The minimal profile: the tree it mounts, its configuration, and its lifetime"
  :long-description
  "The portable subset of `packages/bundle/sdk-minimal` as this port mounts it,
with none of the process host.

TREE.LISP builds the rows as Lisp data and writes them to a file.  CONFIG.LISP
resolves the start options and the environment into the values those rows need
(RESOLVE-CONFIG), mounts the file through EIKONAL.HARNESS.NATIVE.HOST
(BOOT-TREE), and tears both down (DISPOSE-TREE).  ERRORS.LISP carries the one
refusal they all share.

The loader, the scope chain, the event bus, the logger, and the startup audit
are the native host's.  A row still names the `native-context-plugin` bundle the
Cordis adapter used, because the host mounts that shape natively; a hosted rule
is HOST:DEFINE-HOSTED-SERVICE and reads its dependencies with HOST:HOST-SERVICE.

This system opens no socket, reads no terminal, and does not load the SBCL POSIX
layer.  BOOT/MINIMAL-DRIVER is the host that serves the profile from a process;
an editor in the same image depends on this system and on BOOT/TURN only."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               ;; Only CORDIS-BRIDGE reads the Cordis package: it diverts the
               ;; context operations the mounted services still import from
               ;; Cordis to the host.  The loader, scopes, events, logger, and
               ;; audit are the native host's.
               "cordis"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.timer"
               "eikonal.harness.native.session"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               ;; TREE.LISP names these services' keys in its hosted rule and in
               ;; the tool row's inject list, so their packages must exist at read
               ;; time even though this profile mounts only the sandbox-policy one.
               "eikonal.harness.native.ptc-runtime"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.working-directory"
               "eikonal.harness.native.tool-executor"
               ;; The main Agent joins the deployment's live preset composition
               ;; before publication, so BOOT-TREE's caller needs the registry.
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.deepseek-llm-api-extensions"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.llm-retry"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tool-bash-persistent"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess-local"
               "eikonal.harness.native.terminal"
               "eikonal.harness.native.terminal-bash"
               "eikonal.harness.util.crypto"
               ;; TREE.LISP names the HTTP transport as a symbol the llm row reads
               ;; back from the data file, so the package has to exist at read time.
               "eikonal.harness.util.http"
               "eikonal.harness.util.json"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "tree")
                             (:file "cordis-bridge")
                             (:file "config")))))
