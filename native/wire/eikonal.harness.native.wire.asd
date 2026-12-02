(defsystem "eikonal.harness.native.wire"
  :description "The four wire exits as named codec objects"
  :long-description
  "I1 of docs/native-architecture.md: inside the process, objects; at the four
exits, wire plists.  This system makes an exit a named object (encoder, optional
decoder, documentation) and registers the exits a composition ships, so a process
can state exactly which wire formats it speaks.

Each exit owns its own wire model on purpose: the session's keyword plists and the
tool result's string keys are different formats, and normalizing across them is how
the two get confused.  Registration refuses duplicates unless replacement is
explicit, because two exits for one format is how a process starts writing bytes it
cannot read back."
  :version "0.1.0"
  :license "MIT"
  :depends-on ()
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "wire"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.wire/tests"))))

(defsystem "eikonal.harness.native.wire/tests"
  :description "FiveAM suite for the wire exit protocol"
  :depends-on ("eikonal.harness.native.wire"
               "eikonal.harness.native.session"
               "eikonal.harness.native.tools"
               "eikonal.harness.util.json"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.wire/tests '#:run-tests)))
