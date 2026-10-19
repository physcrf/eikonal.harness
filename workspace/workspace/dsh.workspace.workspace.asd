(defsystem "dsh.workspace.workspace"
  :description "Common Lisp port of the workspace registry's entity rules"
  :long-description
  "Port of @deepseek-ai/dsh-workspace's provider-independent half: path qualification and
default titles, the durable record and domain-state shapes with their defaults, and the
entity's session accounting (attach, move, detach, prune).

Not ported: the registry service, the storage domain binding, and the archive/pin commands.

Components load in the order PACKAGE, PATHS, ENTITY, SPEC."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("uiop" "dsh.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "paths")
                             (:file "entity")
                             (:file "spec"))))
  :in-order-to ((test-op (test-op "dsh.workspace.workspace/tests"))))

(defsystem "dsh.workspace.workspace/tests"
  :description "FiveAM test suite for the workspace entity rules"
  :depends-on ("dsh.workspace.workspace" "fiveam" "dsh.util.test-support")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.workspace.workspace/tests '#:run-tests)))
