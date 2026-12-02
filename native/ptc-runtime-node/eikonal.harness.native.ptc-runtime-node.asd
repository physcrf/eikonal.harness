(defsystem "eikonal.harness.native.ptc-runtime-node"
  :description "The Node PTC provider's bounds and policy invalidation as a native system"
  :long-description
  "Native port of @deepseek-ai/dsh-ptc-runtime-node's provider-independent half: the
configuration bounds with their defaults and validation, the process invalidation
a session file-policy change triggers, the output ledger's byte accounting, and
the control channel's frame and write-queue bounds.

The package is the native port's own.  The defaults and ceilings, the
output-ledger and frame-decoder structures, the policy-processes structure, and
the condition family (PTC-RUNTIME-NODE-ERROR with NODE-CONFIG-ERROR,
CHANNEL-FRAME-ERROR, and CHANNEL-OUTPUT-LIMIT-ERROR) are authored here rather
than imported from a legacy package.  The original threw bare platform errors at
these sites; each report keeps the wording the original carried, so the ported
tests search the same substrings, and the code slot is the stable machine tag.

The module has no Cordis plugin and no service: it is a library of provider
decisions, so there is no `cordis:context-get', no define-service class, and no
disposable effect here.  The launch carriers, the persistent REPL, and the
channel's stream stay composition.

Not ported: the launch carriers, the persistent REPL, the channel framing over a
real duplex, and the driver.  Those are composition around these decisions and
need a Node process seam this checkout does not build for this provider.

Components load in the order PACKAGE, ERRORS, CONFIG, POLICY, OUTPUT, CHANNEL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "uiop"
               "eikonal.harness.util.json"
               "eikonal.harness.util.buffer")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "config")
                             (:file "policy")
                             (:file "output")
                             (:file "channel"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.ptc-runtime-node/tests"))))

(defsystem "eikonal.harness.native.ptc-runtime-node/tests"
  :description "FiveAM suite for the native Node PTC provider decisions"
  :depends-on ("eikonal.harness.native.ptc-runtime-node"
               "fiveam"
               "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "output")
                             (:file "channel"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.ptc-runtime-node/tests
                          '#:run-tests)))
