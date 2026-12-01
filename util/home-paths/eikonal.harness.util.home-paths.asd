(defsystem "eikonal.harness.util.home-paths"
  :description "Common Lisp port of the harness user-data path helpers"
  :long-description
  "Port of @deepseek-ai/dsh-home-paths from TypeScript to Common Lisp.

The harness keeps every piece of user data under one root.  RESOLVE-DSH-HOME
picks it, in the original's precedence: an explicit configured path, then
$DSH_HOME when it is not blank, then ~/.eikonal.harness.  EIKONAL.HARNESS.HOME-PATH and EIKONAL.HARNESS.CACHE-PATH
join segments onto it, and EIKONAL.HARNESS.HOME-DISPLAY names it symbolically for a
user-facing message.

CANONICALIZE-WATCH-PATH is not ported: it exists to hand a native filesystem
watcher one spelling of a path through realpath, and this port has no watcher.
See src/home-paths.lisp for the other differences."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "home-paths"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.home-paths/tests"))))

(defsystem "eikonal.harness.util.home-paths/tests"
  :description "FiveAM test suite for the harness home-path Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.home-paths" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "home-paths"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.home-paths/tests '#:run-tests)))
