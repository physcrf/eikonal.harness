(defsystem "eikonal.harness.native.subprocess"
  :description "The subprocess capability seam as a native service"
  :long-description
  "P3 migration of subprocess/subprocess, and the retirement of the legacy
package.  The same-world subprocess capability seam is authored here: an
execution-world executable lookup, fully specified provider-managed process
ranges with raw or collected stdio, one terminal-process primitive, the
credential scrub, and the inherited control channel.  The `cordis:defservice'
tail becomes SUBPROCESS-RUNTIME, a plain DEFINE-SERVICE class that is not a
`cordis:service'.  The seam has no service dependencies of its own, so the
constructor takes only the native service's own name and the class keeps the
disposer list its ACTIVATE resets and its DEACTIVATE runs in reverse.

Every name in the seam is authored here: +SUBPROCESS-SERVICE-NAME+,
+DSH-ENV-PREFIX+, SUBPROCESS-ERROR and its subclasses, the vocabulary readers,
the handle and reader classes, the terminal-process primitive, and the ten
protocol generics.  The retired EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS package is
no longer a dependency, so there is one spelling of the key a consumer resolves,
the condition a provider signals, and the operations every provider implements.

The components load in the order PACKAGE, ERRORS, VOCABULARY, INDEX, CONTROL."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "eikonal.harness.native.service")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "index")
                             (:file "control"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.subprocess/tests"))))

(defsystem "eikonal.harness.native.subprocess/tests"
  :description "FiveAM test suite for the native subprocess seam"
  :depends-on ("eikonal.harness.native.subprocess"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.service"
               "eikonal.harness.util.test-support"
               "cordis"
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
