(defsystem "eikonal.harness.util.workspace-path"
  :description "Common Lisp port of the harness workspace path helpers"
  :long-description
  "Port of @deepseek-ai/dsh-util-workspace-path from TypeScript to Common Lisp.

ABSOLUTE-WORKSPACE-PATH-P classifies a path as POSIX, Windows drive or UNC, and
RESOLVE-WORKSPACE-PATH joins a relative one onto a workspace root without
changing an absolute one.  ABBREVIATE-HOME-PATH, WORKSPACE-TITLE-OF and
PATH-PARTS-OF shorten a path for display, and RELATIVIZE-TO-CWD strips a
workspace root from the front of one.

FILE-ADDRESS-FOR and the address builders name a file as a
`dsh-resource://file/…` URI in either a session scope or an absolute one, and
PARSE-FILE-ADDRESS reads one back without resolving `.` or `..`.

The original's `undefined` is NIL here and its absent optional arguments are
omitted ones.  Its percent codec leans on `encodeURIComponent`, which CL lacks;
the hand-written one keeps the same unreserved set, keeps `:` literal for drive
letters, and refuses a malformed escape the way `decodeURIComponent` does."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "atomic-package")
                             (:file "atomic-errors")
                             (:file "atomic-write")
                             (:file "home-package")
                             (:file "home-paths")
                             (:file "package")
                             (:file "errors")
                             (:file "file-address")
                             (:file "workspace-path"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.workspace-path/tests"))))

(defsystem "eikonal.harness.util.workspace-path/tests"
  :description "FiveAM test suite for the harness workspace path Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.workspace-path" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "file-address")
                             (:file "workspace-path")
                             (:file "home-test-package")
                             (:file "home-test-suite")
                             (:file "home-test-cases")
                             (:file "atomic-test-package")
                             (:file "atomic-test-suite")
                             (:file "atomic-test-cases"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.workspace-path/tests '#:run-tests)))
