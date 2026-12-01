(defsystem "eikonal.harness.subprocess.subprocess"
  :description "Common Lisp port of the harness subprocess capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-subprocess from TypeScript to Common Lisp.

The same-world subprocess capability seam, registered as `ctx.subprocess': an
execution-world executable lookup, fully specified provider-managed process
ranges with raw or collected stdio, and one terminal-process primitive.  Command
defaulting, shell semantics, deadlines, protocol framing, terminal readiness, and
presentation belong to consumers; the local implementation lives in
`eikonal.harness.subprocess.subprocess-local' as it lives in `@deepseek-ai/dsh-subprocess-local'
upstream.

The components load in the order PACKAGE, ERRORS, VOCABULARY, INDEX, CONTROL.
ERRORS comes first because it holds the condition family and the stand-in every
unimplemented member signals; VOCABULARY follows because the handle and reader
classes it declares carry the members that stand-in reports; INDEX is the service
whose methods return those objects; CONTROL is standalone upstream and stays last
for no better reason than that it is last there.

`dsh-http-proxy' is a dependency upstream for one thing only — the proxy overlay
SCRUBBED-PARENT-ENV adds to a child's environment — and that overlay is Node's, so
nothing is imported for it.  See src/index.lisp for the deviation and for why the
rest of the scrub is unchanged."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "index")
                             (:file "control"))))
  :in-order-to ((test-op (test-op "eikonal.harness.subprocess.subprocess/tests"))))

(defsystem "eikonal.harness.subprocess.subprocess/tests"
  :description "FiveAM test suite for the subprocess seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.subprocess.subprocess"
               "sb-posix"
               "fiveam")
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
             (symbol-call '#:eikonal.harness.subprocess.subprocess/tests '#:run-tests)))
