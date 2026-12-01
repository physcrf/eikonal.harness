(defsystem "eikonal.harness.fs.fs-patch"
  :description "Common Lisp port of the Codex-style patch library"
  :long-description
  "Port of @deepseek-ai/dsh-fs-patch from TypeScript to Common Lisp, itself adapted
from OpenAI Codex rust-v0.158.0.

PARSE-PATCH turns one patch body into ordered operations whose paths stay
unresolved, and APPLY-HUNKS applies parsed hunks to LF-normalized text.  Neither
touches the filesystem: the parser only reads the string, and the applier only
answers new text or the first hunk whose anchor could not be located.  That split
is what lets a caller validate a whole patch before it mutates anything."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "parse")
                             (:file "apply"))))
  :in-order-to ((test-op (test-op "eikonal.harness.fs.fs-patch/tests"))))

(defsystem "eikonal.harness.fs.fs-patch/tests"
  :description "FiveAM test suite for the patch library port"
  :depends-on ("alexandria"
               "eikonal.harness.util.test-support"
               "eikonal.harness.fs.fs-patch" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.fs-patch/tests '#:run-tests)))
