(defsystem "eikonal.harness.credentials.credentials"
  :description "Common Lisp port of the harness credential-reference seam"
  :long-description
  "Port of @deepseek-ai/dsh-credentials from TypeScript to Common Lisp.

The service definition for the credential-reference capability seam.  Settings
and composition files carry *references* to secrets — environment-variable names
— while providers own the actual values and their storage.  A consumer resolves
a reference once per operation, so a changed credential reaches the next
operation without a plugin restart, and a configuration surface describes a
reference without ever seeing its value.

Two key spaces answer two questions.  A reference answers what is behind an
environment-variable name, layered over the process environment, a
provider-managed store, and `.env` files, where an empty stored value is absent
everywhere.  A `<scope>/<id>` key answers what credential a plugin holds for one
of its own ids, where nothing can layer and the presence of the record is the
whole fact.

Three parts of the original are not ported.  The two brands are identity casts
over strings, so the constructors validate and return.  The `Remote` wire face
belongs to the typert protocol package this port does not have.  And the
INVARIANT rethrow in the listener fan-out is left out: the only producer of an
INVARIANT-coded failure is the `dsh-invariants` diagnostic service, which this
port records as not ported, so the port would have to invent a condition type
for the check to narrow to.  See src/index.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.credentials.credentials/tests"))))

(defsystem "eikonal.harness.credentials.credentials/tests"
  :description "FiveAM test suite for the harness credential seam Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.credentials.credentials" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "memory")
                             (:file "credentials"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.credentials.credentials/tests '#:run-tests)))
