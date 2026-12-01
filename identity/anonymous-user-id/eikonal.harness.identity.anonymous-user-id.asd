(defsystem "eikonal.harness.identity.anonymous-user-id"
  :description "Common Lisp port of the harness anonymous user id"
  :long-description
  "Port of @deepseek-ai/dsh-anonymous-user-id from TypeScript to Common Lisp.

One random identifier per harness home, kept as a bare line in
`.anonymous-user-id` inside the home RESOLVE-DSH-HOME picks.  It is never derived
from the hostname, a network address, or a git remote, so it correlates telemetry
and feedback without identifying the machine; deleting the file mints a fresh
identity on the next launch.

The id is memoized per resolved file path, so one process touches the disk once.
The first launch is settled by an exclusive create whose loser rereads the
winner's id, and persistence is best-effort: an unwritable home still yields a
usable id for the current run.

The original's `AnonymousUserId` brand has no counterpart, being a compile-time
cast over a string.  See src/index.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "eikonal.harness.util.home-paths" "eikonal.harness.util.crypto")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.identity.anonymous-user-id/tests"))))

(defsystem "eikonal.harness.identity.anonymous-user-id/tests"
  :description "FiveAM test suite for the harness anonymous user id Common Lisp port"
  :depends-on ("eikonal.harness.identity.anonymous-user-id" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "index"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.identity.anonymous-user-id/tests '#:run-tests)))
