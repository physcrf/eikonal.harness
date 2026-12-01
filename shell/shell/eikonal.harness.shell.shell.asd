(defsystem "eikonal.harness.shell.shell"
  :description "Common Lisp port of the harness bash execution capability seam"
  :long-description
  "Port of @deepseek-ai/dsh-shell from TypeScript to Common Lisp.

SHELL-EXECUTOR is the seam's one abstract service, registered as the `shell'
service: one host composes exactly one provider of `ctx.shell', so the providers
share one settings namespace without ever registering it twice.

The components load in the order PACKAGE, ERRORS, VOCABULARY, RENDER, INDEX.
ERRORS comes first because it holds the condition family and the stand-in every
unimplemented member signals; VOCABULARY follows with the request, spec, result,
and process shapes; RENDER carries the exit-status marker parser the shell tools'
presenters round-trip; INDEX is the service, its sandbox-mode fact, and the three
members a provider implements.

`dsh-subprocess' is a dependency because the managed-environment and
captured-output vocabulary belongs to that seam and is re-exported here so bash
consumers keep one import root.  The cancellation argument is a
EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, named in docstrings only: nothing here reads one,
which keeps that dependency off this package."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis" "eikonal.harness.subprocess.subprocess")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "vocabulary")
                             (:file "render")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.shell.shell/tests"))))

(defsystem "eikonal.harness.shell.shell/tests"
  :description "FiveAM test suite for the bash execution seam port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.shell.shell"
               "eikonal.harness.subprocess.subprocess"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "render")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.shell.shell/tests '#:run-tests)))
