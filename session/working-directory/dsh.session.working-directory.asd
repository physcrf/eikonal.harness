(defsystem "dsh.session.working-directory"
  :description "Common Lisp port of the harness session working-directory service"
  :long-description
  "Port of @deepseek-ai/dsh-working-directory from TypeScript to Common Lisp.

The service owns one Session's effective working directory: an explicit SET
validates and commits a change, ENSURE validates the current value and restores the
original project when it disappeared, and GET reads the committed value without
filesystem I/O.  The value is durable through the `workingDirectory' projection,
appears to the model as required runtime context, and each committed change injects
one user-role notice.  The immutable Session header keeps the original project
directory; existing processes and sandbox grants keep their own directories.

Differences from the original are stated in the file headers: the port is
synchronous (no promise chain, no lifecycle controller), cancellation is a checked
condition carrying the caller's reason, and the prompt contribution calls ENSURE
from its own text function instead of a separate assemble listener."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("dsh.core.session"
               "dsh.core.agent"
               "dsh.llm.llm"
               "dsh.fs.fs"
               "dsh.util.home-paths"
               "dsh.util.timeout"
               "dsh.session.session-projection"
               "dsh.core.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "support")
                             (:file "errors")
                             (:file "projection")
                             (:file "service"))))
  :in-order-to ((test-op (test-op "dsh.session.working-directory/tests"))))

(defsystem "dsh.session.working-directory/tests"
  :description "FiveAM test suite for the harness working-directory Common Lisp port"
  :depends-on ("dsh.session.working-directory"
               "dsh.fs.fs-local"
               "dsh.test-support.agent-loop-testkit"
               "dsh.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "working-directory"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.session.working-directory/tests '#:run-tests)))
