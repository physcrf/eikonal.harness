(defsystem "eikonal.harness.fs.fs"
  :description "Common Lisp port of the harness filesystem service definition"
  :long-description
  "Port of @deepseek-ai/dsh-fs from TypeScript to Common Lisp.

The service definition for one execution world's filesystem capability seam: an
abstract FILE-SYSTEM service plus the vocabulary every backend and consumer
shares.  A backend owns stable target identity, process paths and file URIs,
containment, text reads, decoding, binary rejection, and atomic mutations;
read windows and observed-state policy stay with consumers and policy plugins.
EDITTEXT stays here so version check, literal match, and rewrite share one
critical section.

The vocabulary is Common Lisp data rather than a type layer: each TypeScript
interface is a plist whose shape TYPES.LISP documents, with one reader per
member.  The two branded-id constructors are gone, because a brand is a
compile-time-only identity cast and this port has no compile-time nominal types.
There is no asynchrony, so a chunk stream is a general vector and every method
answers its value.  The three `fs/*` events are declared here as names and
documented signatures; the port's event bus carries no declarations.

FSERROR is a CONDITION extending the harness error base, and its closed code set
is a runtime check the original only had at compile time.  The sandbox policy a
mutation may carry is accepted and documented as a plist, not declared as a type,
because this batch has no sandboxing backend.  See src/service.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis" "eikonal.harness.native.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "eikonal.harness.fs.fs/tests"))))

(defsystem "eikonal.harness.fs.fs/tests"
  :description "FiveAM test suite for the harness filesystem seam Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.fs.fs" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "service"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.fs/tests '#:run-tests)))
