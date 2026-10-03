(defsystem "dsh.session.session-checkpoint-policy"
  :description "Common Lisp port of the harness semantic durability checkpoints"
  :long-description
  "Port of @deepseek-ai/dsh-session-checkpoint-policy from TypeScript to Common
Lisp.

Three listeners make committed work durable where a crash could lose it: the
model request's logged prefix is flushed before the adapter is constructed, a
top-level tool call's recorded dispatch is flushed before its body runs, and the
preceding step's commits are flushed before the next request.  Every checkpoint is
fail-closed — a flush that signals prevents the downstream side effect — and a
call cancelled while its tool checkpoint was in flight answers the canonical
aborted-before-dispatch result.

See src/index.lisp for the deviations, chief among them the checkpoint being the
session store's own flush rather than a persistence service method, and the
Loader namespace guard having no counterpart because a DEFPLUGIN registers its
metadata on the name symbol.

The components load in the order PACKAGE, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "dsh.core.session"
               "dsh.session.session-persistence"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.llm.llm"
               "dsh.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "dsh.session.session-checkpoint-policy/tests"))))

(defsystem "dsh.session.session-checkpoint-policy/tests"
  :description "FiveAM test suite for the semantic durability checkpoint port"
  :depends-on ("dsh.session.session-checkpoint-policy"
               "cordis"
               "dsh.core.session"
               "dsh.session.session-persistence"
               "dsh.core.tools"
               "dsh.core.agent"
               "dsh.core.system-prompt"
               "dsh.llm.llm"
               "dsh.util.timeout"
               "dsh.util.json"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.session.session-checkpoint-policy/tests '#:run-tests)))
