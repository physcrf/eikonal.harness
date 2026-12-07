(defsystem "eikonal.harness.boot.delivery"
  :description "The executable image: a standard-driver entry, its CLI, and the dev variant"
  :long-description
  "The deployment surface I6 of docs/native-architecture.md asks for: a
`save-lisp-and-die' path whose entry mounts EIKONAL.HARNESS.BOOT.STANDARD-DRIVER's
tree without ASDF or a compiler at startup, plus a development image that loads
Slynk when the build host has it.

The image is one build with a kind:

  prod  no Slynk, the production debug policy, reports the startup audit and
        exits 0 when every row activated.
  dev   Slynk when present, the debug policy, holds after a successful boot so
        a client can attach, unless --once is stated.

ENTRY-POINT is the saved toplevel.  MAIN parses the command line, reads the
configuration file as data (never evaluates it), applies the documented debug
policy seam, and boots the tree.  BUILD-IMAGE/ BUILD-PROD-IMAGE/
BUILD-DEV-IMAGE save the image; tools/build-image.sh is the wrapper.

The debug policy itself belongs to P4: this system only calls
*DEBUG-POLICY-INSTALLER* when a P4 system registers one and supplies a small
fail-closed fallback otherwise (see docs/image-deployment.md)."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.boot.standard-driver" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "options")
                             (:file "entry")
                             (:file "lock")
                             (:file "build"))))
  :in-order-to ((test-op (test-op "eikonal.harness.boot.delivery/tests"))))

(defsystem "eikonal.harness.boot.delivery/tests"
  :description "FiveAM suite for the image entry and the hot-reload contract"
  :depends-on ("eikonal.harness.boot.delivery"
               "eikonal.harness.boot.turn"
               "eikonal.harness.native.session"
               "eikonal.harness.native.agent"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "options")
                             (:file "debug-policy")
                             (:file "reload"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.boot.delivery/tests '#:run-tests)))
