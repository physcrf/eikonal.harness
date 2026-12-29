(defsystem "eikonal.harness.boot.minimal"
  :description "The minimal profile: the tree it mounts, its configuration, and its lifetime"
  :long-description
  "The portable subset of `packages/bundle/sdk-minimal` as this port mounts it,
with none of the process host.

TREE.LISP is the composition root: it builds the service objects with
MAKE-INSTANCE (dependencies resolved as objects), owns the deployment manifest,
and answers the constructor for each row.  CONFIG.LISP resolves the start
options and the environment into the values those constructors need
(RESOLVE-CONFIG), mounts the rows through EIKONAL.HARNESS.NATIVE.HOST
(BOOT-TREE), and tears the host down (DISPOSE-TREE).  ERRORS.LISP carries the one
refusal they all share.

The loader, the scope chain, the event bus, the logger, and the startup audit
are the native host's.  A row names `native-context-plugin`, the service-bundle
shape the host mounts, and carries its constructor function; RH3.1 removed the
keyword rules and the `:provide' mapping from this profile, so the manifest no
longer needs a file round trip or a second name table.

This system opens no socket, reads no terminal, and does not load the SBCL POSIX
layer.  A process entry is a separate system (BOOT/DELIVERY is the standard
profile's); an editor in the same image depends on this system and on BOOT/TURN
only."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.native.config"
               "eikonal.harness.native.host"
               "eikonal.harness.native.service"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.agent-loop"
               "eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.metrics"
               "eikonal.harness.native.system-prompt"
               "eikonal.harness.native.tools"
               ;; TREE.LISP names these services' keys in its hosted rule and in
               ;; the tool row's inject list, so their packages must exist at read
               ;; time even though this profile mounts only the sandbox-policy one.
               "eikonal.harness.native.tools"
               "eikonal.harness.native.user-approval"
               "eikonal.harness.native.workspace"
               "eikonal.harness.native.tool-bundle"
               ;; The main Agent joins the deployment's live preset composition
               ;; before publication, so BOOT-TREE's caller needs the registry.
               "eikonal.harness.native.agent-preset-registry"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.llm"
               "eikonal.harness.native.session-persistence-jsonl"
               "eikonal.harness.native.agent"
               "eikonal.harness.native.llm-deepseek"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.sandbox"
               "eikonal.harness.native.session-projection"
               "eikonal.harness.native.tool-bundle"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.subprocess"
               "eikonal.harness.native.shell"
               "eikonal.harness.native.shell"
               "eikonal.harness.util.crypto"
               ;; TREE.LISP names the HTTP transport as a symbol the llm row reads
               ;; back from the data file, so the package has to exist at read time.
               "eikonal.harness.util.http"
               "eikonal.harness.util.json"
               "eikonal.harness.util.output-retention"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "tree")
                             (:file "config"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.minimal/tests"))))

(defsystem "eikonal.harness.boot.minimal/tests"
  :description "FiveAM suite for the minimal profile's object graph and service table"
  :depends-on ("eikonal.harness.boot.minimal"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.minimal/tests '#:run-tests)))
