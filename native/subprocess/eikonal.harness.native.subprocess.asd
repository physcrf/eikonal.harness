(defsystem "eikonal.harness.native.subprocess"
  :description "The subprocess capability seam as a native service"
  :long-description
  "Port of subprocess/subprocess,   The same-world subprocess capability seam is authored here: an
execution-world executable lookup, fully specified provider-managed process
ranges with raw or collected stdio, one terminal-process primitive, the
credential scrub, and the inherited control channel.  The upstream's `defservice'
tail becomes SUBPROCESS-RUNTIME, a plain DEFINE-SERVICE class that is not a
a framework service.  The seam has no service dependencies of its own, so the
constructor takes only the native service's own name and the class keeps the
disposer list its ACTIVATE resets and its DEACTIVATE runs in reverse.

Every name in the seam is authored here: +SUBPROCESS-SERVICE-NAME+,
+DSH-ENV-PREFIX+, SUBPROCESS-ERROR and its subclasses, the vocabulary readers,
the handle and reader classes, the terminal-process primitive, and the ten
protocol generics.  The retired EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS package is
no longer a dependency, so there is one spelling of the key a consumer resolves,
the condition a provider signals, and the operations every provider implements.

The components load in the order PACKAGE, ERRORS, VOCABULARY, INDEX, CONTROL."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service"
               ;; merged from native/subprocess-local (RH3.4): the local
               ;; backend is the protocol's implementation.
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.threads"
               "eikonal.harness.util.timeout"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "index")
                             (:file "control")
                             ;; merged from native/subprocess-local.
                             (:file "subprocess-local-package")
                             (:file "subprocess-local-errors")
                             (:file "subprocess-local-collect")
                             (:file "subprocess-local-spawn")
                             (:file "subprocess-local-inspector")
                             (:file "subprocess-local-shell-activity")
                             (:file "subprocess-local-index")
                             (:file "subprocess-local-terminal"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.subprocess/tests"))))

(defsystem "eikonal.harness.native.subprocess/tests"
  :description "FiveAM test suite for the native subprocess seam"
  :depends-on ("eikonal.harness.native.subprocess"

               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam"
               "sb-posix")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "vocabulary")
                             (:file "service")
                             (:file "control")
                             (:file "egress"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.subprocess/tests '#:run-tests)))

(defsystem "eikonal.harness.native.subprocess/local.tests"
  :description "FiveAM suite for the local subprocess backend merged into subprocess"
  :depends-on ("eikonal.harness.native.subprocess"
               "eikonal.harness.util.test-support"
               "eikonal.harness.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "subprocess-local-package")
                             (:file "subprocess-local-suite")
                             (:file "subprocess-local-resolve")
                             (:file "subprocess-local-spawn")
                             (:file "subprocess-local-collect")
                             (:file "subprocess-local-terminal")
                             (:file "subprocess-local-service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.subprocess-local/tests
                          '#:run-tests)))
